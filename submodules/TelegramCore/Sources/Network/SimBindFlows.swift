import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
import SimBindRules
internal import TelegramApi

/// Flow B's SMS, as the UI shows it: the composer opens once per `presentationId`.
public struct EngineSimBindSmsChallenge: Equatable {
    /// A new one each time the composer should open.
    public let presentationId: Int64
    public let token: String
    /// Where the SMS goes.
    public let number: String
    public let expires: Int32
    /// The composer reported the SMS sent: the flow asks the server every few seconds whether it arrived.
    public let polling: Bool

    public init(presentationId: Int64, token: String, number: String, expires: Int32, polling: Bool) {
        self.presentationId = presentationId
        self.token = token
        self.number = number
        self.expires = expires
        self.polling = polling
    }
}

/// Flow A's code, as `account.requestSimBind` sent it.
public struct EngineSimBindCode: Equatable {
    public let type: SentAuthorizationCodeType
    public let nextType: AuthorizationCodeNextType?
    public let timeout: Int32?

    public init(type: SentAuthorizationCodeType, nextType: AuthorizationCodeNextType?, timeout: Int32?) {
        self.type = type
        self.nextType = nextType
        self.timeout = timeout
    }
}

public enum EngineSimBindFlowFailure: Equatable {
    /// iOS's SIM check was declined.
    case permissionDenied
    /// The device cannot check the SIM (no SIM of the account, not supported).
    case unsupportedHere
    /// Another device is the main one and the server keeps it.
    case strongPrimaryExists
    /// The SMS came from another number. The challenge is kept for Send Again.
    case senderMismatch
    case smsExpired
    case invalidCode
    case codeExpired
    case tooManyAttempts(seconds: Int32)
    case notInScope
    case failed
}

public enum EngineSimBindFlowState: Equatable {
    case idle
    /// A check, a request or a confirmation is under way.
    case checking
    case waitingForSms(EngineSimBindSmsChallenge)
    case codeSent(EngineSimBindCode)
    /// From the state the server applied, never from the call's success.
    case done(SimBindFlowOutcome)
    case failed(EngineSimBindFlowFailure)
}

/// The account's SIM-binding flow and what the flows learned in this process.
public struct EngineSimBindProgress: Equatable {
    public var flow: EngineSimBindFlowState
    /// A matched report the server did not take: the main device's action becomes a rebind, until a verified report.
    public var escalated: Bool
    /// Ways the server said are unavailable (`SIM_BIND_UNAVAILABLE`), for the rest of the process.
    public var unavailableWays: Set<SimBindWay>
    /// The server answered `SIM_BIND_NOT_IN_SCOPE`.
    public var notInScope: Bool

    public init(flow: EngineSimBindFlowState = .idle, escalated: Bool = false, unavailableWays: Set<SimBindWay> = Set(), notInScope: Bool = false) {
        self.flow = flow
        self.escalated = escalated
        self.unavailableWays = unavailableWays
        self.notInScope = notInScope
    }
}

/// SIM binding (India), Part 3: binding and verifying (spec F), on the context's queue. One flow at a time: starting one
/// cancels the running one. Every success's state goes through the context (`applyAnswer`, or a probe when the answer
/// carries none) and the outcome is read from it (`simBindFlowOutcome`).
///
/// - Verify Now / Allow SIM Check: an interactive check, a new `seq`, `account.reportSimStatus` (`recovery`,
///   `permission_result`).
/// - Flow C (native): `account.requestSimBindNative`'s nonce, an interactive check (again with a new nonce, once, when
///   it took longer than `nativeRecheckAfter`), a new `seq`, `account.confirmSimBindNative` (`bind`). Nothing is sent
///   for a check that is not native-eligible.
/// - Flow B (SMS): `account.requestSimBindOutbound`'s challenge, the composer, then `account.confirmSimBindOutbound`
///   every `outboundPoll` until the challenge expires. A token is never sent after its expiry.
/// - Flow A (code): `account.requestSimBind`, then `account.confirmSimBind` without a SIM or a status.
///
/// The report flows and Flow C hold the reporter's `flowRunning` (routine triggers are dropped) until they end; the
/// account counts a task while a flow checks, sends or polls. Logs never carry the number, token, nonce or code.
final class SimBindFlows {
    private struct Challenge {
        let id: Int
        let token: String
        let number: String
        let expires: Int32
        /// `CFAbsoluteTimeGetCurrent()` past which the token is never sent.
        let deadline: Double
    }

    private struct Nonce {
        let value: String
        let deadline: Double
        let receivedAt: Double
    }

    /// Without the server's time, a challenge lives this long from its receipt.
    private static let fallbackLifetime: Double = 120.0

    private let queue: Queue
    private weak var context: SimBindStateContext?
    private weak var network: Network?
    private weak var postbox: Postbox?
    private let accountPeerId: PeerId
    private let timings: SimBindTimings

    private let progressPromise = ValuePromise<EngineSimBindProgress>(EngineSimBindProgress(), ignoreRepeated: true)
    private var progressValue = EngineSimBindProgress()

    var progress: Signal<EngineSimBindProgress, NoError> {
        return self.progressPromise.get()
    }

    /// The running step's request or check.
    private let workDisposable = MetaDisposable()
    /// The next poll.
    private let pollTimer = MetaDisposable()
    private let expiryTimer = MetaDisposable()
    /// Bumped whenever the running work stops: an answer of an earlier generation is dropped.
    private var generation = 0
    private var holdsLineage = false
    private var active = false
    /// The running flow's last iOS check, with what its diagnostics event is read from (taken as the check began): recorded
    /// when the flow ends, another begins (Flow C falling back to an SMS too) or it is cancelled (Part 4).
    private var pendingCheck: (check: SimDiagnosticCheck, snapshot: SimDiagnosticSnapshot)?
    /// A Flow B or A attempt runs: its end is recorded once (`flowEnded`), at the first end that is not a sender mismatch
    /// or a wrong code (both can be tried again); a cancel or a new flow records none.
    private var attemptRunning = false
    /// The diagnostics episode open as the attempt began: its end keeps it, though the answer that ends the episode is
    /// applied first.
    private var attemptEpisodeId: String?
    /// Whether a flow the user started is running (Part 4's `cleared_tap`). On `queue`.
    var isActive: Bool {
        return self.active
    }
    private var challenge: Challenge?
    private var lastChallengeId = 0
    private var lastPresentationId: Int64 = 0
    private var phoneCodeHash: String?
    /// Whether this device was the main one when the running flow began: a state read apart from a binding call's own
    /// answer then proves the binding only if the server asks nothing more (`simBindStateProvesBinding`).
    private var wasMainAtStart = false

    init(queue: Queue, context: SimBindStateContext, network: Network, postbox: Postbox, accountPeerId: PeerId, timings: SimBindTimings) {
        self.queue = queue
        self.context = context
        self.network = network
        self.postbox = postbox
        self.accountPeerId = accountPeerId
        self.timings = timings
    }

    deinit {
        self.workDisposable.dispose()
        self.pollTimer.dispose()
        self.expiryTimer.dispose()
    }

    // MARK: - Flows

    /// Verify Now (`recovery`) or Allow SIM Check (`permission_result`).
    func startReport(allow: Bool) {
        let generation = self.begin(holdsLineage: true)
        let trigger: SimReportTrigger = allow ? .permissionResult : .recovery
        Logger.shared.log("SimBind", "flow: report (\(trigger.rawValue))")
        self.check(generation: generation, trigger: trigger) { [weak self] observation in
            guard let self else {
                return
            }
            guard let report = simStatusReport(observation) else {
                Logger.shared.log("SimBind", "flow: the check failed, nothing sent")
                self.end(.failed(.failed))
                return
            }
            self.allocate(generation: generation) { [weak self] seq in
                guard let self else {
                    return
                }
                let status = makeInputSimStatus(report, trigger: trigger, seq: seq)
                self.send(Api.functions.account.reportSimStatus(status: status), generation: generation, completion: { [weak self] state in
                    self?.reportAnswered(state, report: report)
                }, failure: { [weak self] text in
                    guard let self else {
                        return
                    }
                    self.end(.failed(self.failure(simBindErrorAction(flow: .report, error: text))))
                })
            }
        }
    }

    /// Flow C. `fallBackToSms` (Make Main) continues with an SMS when another device is the strong main.
    func startNative(fallBackToSms: Bool) {
        let generation = self.begin(holdsLineage: true)
        Logger.shared.log("SimBind", "flow: native")
        self.requestNonce(generation: generation, fallBackToSms: fallBackToSms, rechecked: false)
    }

    /// Flow B with a new challenge.
    func startOutbound() {
        let generation = self.begin(holdsLineage: false)
        self.attemptRunning = true
        self.attemptEpisodeId = self.context?.diagnostics?.snapshot().episodeId
        Logger.shared.log("SimBind", "flow: SMS")
        guard let network = self.liveNetwork() else {
            return
        }
        self.run(network.request(Api.functions.account.requestSimBindOutbound(), automaticFloodWait: false), generation: generation, next: { [weak self] result in
            guard let self else {
                return
            }
            switch result {
            case let .simBindChallenge(data):
                guard let number = data.numbers.first else {
                    Logger.shared.log("SimBind", "flow: SMS: no number")
                    self.end(.failed(.failed))
                    return
                }
                self.lastChallengeId += 1
                let challenge = Challenge(id: self.lastChallengeId, token: data.token, number: number, expires: data.expires, deadline: self.deadline(expires: data.expires))
                self.challenge = challenge
                self.armExpiry(challenge)
                self.presentComposer()
            }
        }, error: { [weak self] text in
            guard let self else {
                return
            }
            let action = simBindErrorAction(flow: .outbound, error: text)
            if case .unavailable = action {
                self.update { $0.unavailableWays.insert(.sms) }
            }
            self.end(.failed(self.failure(action)))
        })
    }

    /// Open Messages Again, Send Again: the kept challenge with a new `presentationId`; past its expiry, `smsExpired`.
    func reopenComposer() {
        guard let challenge = self.challenge else {
            return
        }
        switch self.progressValue.flow {
        case .waitingForSms, .failed(.senderMismatch):
            break
        default:
            return
        }
        if CFAbsoluteTimeGetCurrent() >= challenge.deadline {
            self.expired()
            return
        }
        self.presentComposer()
    }

    /// The composer closed: `sent` (sent, or failed to send) starts polling; cancelled keeps the challenge waiting.
    func composerFinished(presentationId: Int64, sent: Bool) {
        guard case let .waitingForSms(shown) = self.progressValue.flow, shown.presentationId == presentationId, !shown.polling, let challenge = self.challenge else {
            return
        }
        guard sent else {
            Logger.shared.log("SimBind", "flow: SMS: the composer was cancelled")
            return
        }
        self.stopWork()
        let generation = self.generation
        self.setActive(true)
        self.setFlow(.waitingForSms(EngineSimBindSmsChallenge(presentationId: shown.presentationId, token: challenge.token, number: challenge.number, expires: challenge.expires, polling: true)))
        Logger.shared.log("SimBind", "flow: SMS: polling")
        self.schedulePoll(after: self.timings.outboundPoll, generation: generation)
    }

    /// Flow A: a new `account.requestSimBind` each time.
    func requestCode() {
        let generation = self.begin(holdsLineage: false)
        self.attemptRunning = true
        self.attemptEpisodeId = self.context?.diagnostics?.snapshot().episodeId
        Logger.shared.log("SimBind", "flow: code")
        guard let network = self.liveNetwork() else {
            return
        }
        let settings: Api.CodeSettings = .codeSettings(.init(flags: 0, logoutTokens: nil, token: nil, appSandbox: nil, simStatus: nil))
        self.run(network.request(Api.functions.account.requestSimBind(settings: settings), automaticFloodWait: false), generation: generation, next: { [weak self] sentCode in
            guard let self else {
                return
            }
            switch sentCode {
            case let .sentCode(data):
                self.phoneCodeHash = data.phoneCodeHash
                self.stopWork()
                self.setFlow(.codeSent(EngineSimBindCode(type: SentAuthorizationCodeType(apiType: data.type), nextType: data.nextType.map(AuthorizationCodeNextType.init(apiType:)), timeout: data.timeout)))
            case .sentCodeSuccess, .sentCodePaymentRequired:
                Logger.shared.log("SimBind", "flow: code: unexpected answer")
                self.end(.failed(.failed))
            }
        }, error: { [weak self] text in
            guard let self else {
                return
            }
            self.end(.failed(self.failure(simBindErrorAction(flow: .code, error: text))))
        })
    }

    /// Flow A's confirmation, after `codeSent` or an invalid code.
    func confirmCode(_ code: String) {
        guard let phoneCodeHash = self.phoneCodeHash else {
            return
        }
        switch self.progressValue.flow {
        case .codeSent, .failed(.invalidCode):
            break
        default:
            return
        }
        self.stopWork()
        let generation = self.generation
        self.setActive(true)
        self.setFlow(.checking)
        Logger.shared.log("SimBind", "flow: code: confirming")
        self.send(Api.functions.account.confirmSimBind(flags: 0, phoneCodeHash: phoneCodeHash, phoneCode: code, sim: nil, status: nil), generation: generation, completion: { [weak self] state in
            guard let self else {
                return
            }
            self.phoneCodeHash = nil
            self.finish(kind: .code, state: state)
        }, failure: { [weak self] text in
            guard let self else {
                return
            }
            let action = simBindErrorAction(flow: .code, error: text)
            if action != .invalidCode {
                self.phoneCodeHash = nil
            }
            self.end(.failed(self.failure(action)))
        })
    }

    func cancel() {
        Logger.shared.log("SimBind", "flow: cancelled")
        self.stopWork()
        self.recordPendingCheck()
        self.attemptRunning = false
        self.dropChallenge()
        self.phoneCodeHash = nil
        self.setFlow(.idle)
    }

    /// A fresh state was applied (a push, a probe, any answer): one that proves the binding (`provesBinding`: this device
    /// main, and nothing more asked of it when it already was) ends the polling.
    func stateApplied(_ state: SimBindState) {
        guard case let .waitingForSms(shown) = self.progressValue.flow, shown.polling, self.provesBinding(state) else {
            return
        }
        Logger.shared.log("SimBind", "flow: SMS: the state says main device")
        self.dropChallenge()
        self.end(.done(.thisIsMainDevice))
    }

    // MARK: - Steps

    private func reportAnswered(_ state: SimBindState?, report: SimStatusReport) {
        guard let state else {
            self.end(.failed(.failed))
            return
        }
        let outcome = self.outcome(kind: .report, state: state)
        if outcome == .verified {
            self.update { $0.escalated = false }
            self.end(.done(.verified))
        } else if report.status == .matched {
            self.update { $0.escalated = simEscalates(reportMatched: true, outcome: outcome) }
            Logger.shared.log("SimBind", "flow: report matched, not taken")
            self.end(.done(outcome))
        } else {
            self.end(.failed(report.status == .noPermission ? .permissionDenied : .unsupportedHere))
        }
    }

    private func requestNonce(generation: Int, fallBackToSms: Bool, rechecked: Bool) {
        guard let network = self.liveNetwork() else {
            return
        }
        self.run(network.request(Api.functions.account.requestSimBindNative(), automaticFloodWait: false), generation: generation, next: { [weak self] result in
            guard let self else {
                return
            }
            switch result {
            case let .simBindNonce(data):
                let nonce = Nonce(value: data.nonce, deadline: self.deadline(expires: data.expires), receivedAt: CFAbsoluteTimeGetCurrent())
                self.check(generation: generation, trigger: .bind) { [weak self] observation in
                    guard let self else {
                        return
                    }
                    if !rechecked && CFAbsoluteTimeGetCurrent() - nonce.receivedAt > self.timings.nativeRecheckAfter {
                        Logger.shared.log("SimBind", "flow: native: the check took long, a new nonce")
                        self.requestNonce(generation: generation, fallBackToSms: fallBackToSms, rechecked: true)
                        return
                    }
                    self.confirmNative(nonce: nonce, observation: observation, generation: generation, fallBackToSms: fallBackToSms)
                }
            }
        }, error: { [weak self] text in
            self?.nativeFailed(text, nonce: nil, status: nil, retries: 0, generation: generation, fallBackToSms: fallBackToSms)
        })
    }

    private func confirmNative(nonce: Nonce, observation: SimCheckObservation, generation: Int, fallBackToSms: Bool) {
        let report = simStatusReport(observation)
        guard simIsNativeEligible(observation), let report else {
            Logger.shared.log("SimBind", "flow: native: the check is not eligible, nothing sent")
            if let report {
                self.end(.failed(report.status == .noPermission ? .permissionDenied : .unsupportedHere))
            } else {
                self.end(.failed(.failed))
            }
            return
        }
        self.allocate(generation: generation) { [weak self] seq in
            let status = makeInputSimStatus(report, trigger: .bind, seq: seq)
            self?.sendNativeConfirmation(nonce: nonce, status: status, retries: 0, generation: generation, fallBackToSms: fallBackToSms)
        }
    }

    /// The same nonce and status each time: a retry sends these same bytes.
    private func sendNativeConfirmation(nonce: Nonce, status: Api.InputSimStatus, retries: Int, generation: Int, fallBackToSms: Bool) {
        self.send(Api.functions.account.confirmSimBindNative(nonce: nonce.value, status: status), generation: generation, completion: { [weak self] state in
            self?.finish(kind: .native, state: state)
        }, failure: { [weak self] text in
            self?.nativeFailed(text, nonce: nonce, status: status, retries: retries, generation: generation, fallBackToSms: fallBackToSms)
        })
    }

    private func nativeFailed(_ text: String, nonce: Nonce?, status: Api.InputSimStatus?, retries: Int, generation: Int, fallBackToSms: Bool) {
        let action = simBindErrorAction(flow: .native, error: text)
        switch action {
        case .unavailable:
            Logger.shared.log("SimBind", "flow: native unavailable, an SMS instead")
            self.update { $0.unavailableWays.insert(.native) }
            self.startOutbound()
        case .strongPrimaryExists where fallBackToSms:
            Logger.shared.log("SimBind", "flow: native: another device is the strong main, an SMS instead")
            self.startOutbound()
        case .storeFailed:
            guard let nonce, let status else {
                self.end(.failed(.failed))
                return
            }
            Logger.shared.log("SimBind", "flow: native: store failed, asking")
            self.probe(generation: generation) { [weak self] state in
                guard let self else {
                    return
                }
                if let state, self.provesBinding(state) {
                    self.end(.done(.thisIsMainDevice))
                } else if retries < 2 && CFAbsoluteTimeGetCurrent() < nonce.deadline {
                    Logger.shared.log("SimBind", "flow: native: confirming again")
                    self.sendNativeConfirmation(nonce: nonce, status: status, retries: retries + 1, generation: generation, fallBackToSms: fallBackToSms)
                } else {
                    self.end(.failed(.failed))
                }
            }
        default:
            self.end(.failed(self.failure(action)))
        }
    }

    private func presentComposer() {
        guard let challenge = self.challenge else {
            return
        }
        self.stopWork()
        self.lastPresentationId += 1
        self.setFlow(.waitingForSms(EngineSimBindSmsChallenge(presentationId: self.lastPresentationId, token: challenge.token, number: challenge.number, expires: challenge.expires, polling: false)))
    }

    private func schedulePoll(after seconds: Double, generation: Int) {
        self.pollTimer.set((Signal<Never, NoError>.complete()
        |> delay(seconds, queue: self.queue)).start(completed: { [weak self] in
            self?.poll(generation: generation)
        }))
    }

    private func poll(generation: Int) {
        guard generation == self.generation, let challenge = self.challenge else {
            return
        }
        guard CFAbsoluteTimeGetCurrent() < challenge.deadline else {
            self.expired()
            return
        }
        self.send(Api.functions.account.confirmSimBindOutbound(token: challenge.token), generation: generation, completion: { [weak self] state in
            guard let self else {
                return
            }
            self.dropChallenge()
            self.finish(kind: .outbound, state: state)
        }, failure: { [weak self] text in
            self?.pollFailed(text, generation: generation)
        })
    }

    private func pollFailed(_ text: String, generation: Int) {
        guard let challenge = self.challenge else {
            return
        }
        let action = simBindErrorAction(flow: .outbound, error: text)
        switch action {
        case .keepPolling:
            self.schedulePoll(after: self.timings.outboundPoll, generation: generation)
        case let .floodWait(seconds):
            if CFAbsoluteTimeGetCurrent() + Double(seconds) < challenge.deadline {
                Logger.shared.log("SimBind", "flow: SMS: flood wait \(seconds) s")
                self.schedulePoll(after: Double(seconds), generation: generation)
            } else {
                self.dropChallenge()
                self.end(.failed(.tooManyAttempts(seconds: seconds)))
            }
        case .senderMismatch:
            // The challenge stays for Send Again.
            Logger.shared.log("SimBind", "flow: SMS: sender mismatch")
            self.end(.failed(.senderMismatch))
        case .tokenInvalid:
            Logger.shared.log("SimBind", "flow: SMS: token invalid, asking")
            self.dropChallenge()
            self.probe(generation: generation) { [weak self] state in
                guard let self else {
                    return
                }
                if let state, self.provesBinding(state) {
                    self.end(.done(.thisIsMainDevice))
                } else {
                    self.end(.failed(.failed))
                }
            }
        case .unavailable:
            self.update { $0.unavailableWays.insert(.sms) }
            self.dropChallenge()
            self.end(.failed(.failed))
        default:
            self.dropChallenge()
            self.end(.failed(self.failure(action)))
        }
    }

    private func armExpiry(_ challenge: Challenge) {
        let seconds = max(0.0, challenge.deadline - CFAbsoluteTimeGetCurrent())
        self.expiryTimer.set((Signal<Never, NoError>.complete()
        |> delay(seconds, queue: self.queue)).start(completed: { [weak self] in
            guard let self, self.challenge?.id == challenge.id else {
                return
            }
            // A failed flow keeps its expired challenge: Send Again then says it expired.
            if case .waitingForSms = self.progressValue.flow {
                self.expired()
            }
        }))
    }

    private func expired() {
        Logger.shared.log("SimBind", "flow: SMS: the challenge expired")
        self.dropChallenge()
        self.end(.failed(.smsExpired))
    }

    // MARK: - Plumbing

    /// A new flow: the running one stops, with its challenge and code.
    private func begin(holdsLineage: Bool) -> Int {
        self.stopWork()
        self.recordPendingCheck()
        self.attemptRunning = false
        self.dropChallenge()
        self.phoneCodeHash = nil
        if let state = self.context?.lastKnownState {
            self.wasMainAtStart = state.bound && state.primary
        } else {
            self.wasMainAtStart = false
        }
        self.setHoldsLineage(holdsLineage)
        self.setActive(true)
        self.setFlow(.checking)
        return self.generation
    }

    /// Stops what runs; answers still on their way are dropped.
    private func stopWork() {
        self.generation += 1
        self.workDisposable.set(nil)
        self.pollTimer.set(nil)
        self.setHoldsLineage(false)
        self.setActive(false)
    }

    private func end(_ flow: EngineSimBindFlowState) {
        self.stopWork()
        self.setFlow(flow)
        self.recordPendingCheck()
        if self.attemptRunning && flow != .failed(.senderMismatch) && flow != .failed(.invalidCode) {
            self.attemptRunning = false
            if let diagnostics = self.context?.diagnostics {
                var snapshot = diagnostics.snapshot()
                snapshot.episodeId = self.attemptEpisodeId ?? snapshot.episodeId
                diagnostics.record(.flowEnded, snapshot: snapshot)
            }
        }
    }

    private func recordPendingCheck() {
        guard let pending = self.pendingCheck else {
            return
        }
        self.pendingCheck = nil
        self.context?.diagnostics?.record(.check(pending.check), snapshot: pending.snapshot)
    }

    private func finish(kind: SimBindFlowKind, state: SimBindState?) {
        guard let state else {
            self.end(.failed(.failed))
            return
        }
        self.end(.done(self.outcome(kind: kind, state: state)))
    }

    private func dropChallenge() {
        self.challenge = nil
        self.expiryTimer.set(nil)
    }

    private func provesBinding(_ state: SimBindState) -> Bool {
        return simBindStateProvesBinding(wasMainAtStart: self.wasMainAtStart, bound: state.bound, primary: state.primary, restricted: state.restricted, limited: state.limited, hasPrompt: state.prompt != nil)
    }

    private func outcome(kind: SimBindFlowKind, state: SimBindState) -> SimBindFlowOutcome {
        return simBindFlowOutcome(kind: kind, bound: state.bound, primary: state.primary, restricted: state.restricted, limited: state.limited, hasPrompt: state.prompt != nil)
    }

    private func failure(_ action: SimBindErrorAction) -> EngineSimBindFlowFailure {
        switch action {
        case let .floodWait(seconds):
            return .tooManyAttempts(seconds: seconds)
        case .notInScope:
            self.update { $0.notInScope = true }
            return .notInScope
        case .strongPrimaryExists:
            return .strongPrimaryExists
        case .senderMismatch:
            return .senderMismatch
        case .invalidCode:
            return .invalidCode
        case .codeExpired:
            return .codeExpired
        default:
            return .failed
        }
    }

    /// The server's time against `expires`, measured from now on this device's clock.
    private func deadline(expires: Int32) -> Double {
        let now = CFAbsoluteTimeGetCurrent()
        let remoteNow = self.network?.getApproximateRemoteTimestamp() ?? 0
        if remoteNow > 0 {
            return now + Double(Int64(expires) - Int64(remoteNow))
        }
        return now + SimBindFlows.fallbackLifetime
    }

    private func update(_ f: (inout EngineSimBindProgress) -> Void) {
        var progress = self.progressValue
        f(&progress)
        self.progressValue = progress
        self.progressPromise.set(progress)
    }

    private func setFlow(_ flow: EngineSimBindFlowState) {
        self.update { $0.flow = flow }
    }

    private func setActive(_ value: Bool) {
        if self.active == value {
            return
        }
        self.active = value
        self.context?.reportRunning(value ? 1 : -1)
    }

    private func setHoldsLineage(_ value: Bool) {
        if self.holdsLineage == value {
            return
        }
        self.holdsLineage = value
        self.context?.reporter?.flowRunning = value
    }

    /// The network, unless the account is gone (a closed gate never answers): then the flow fails.
    private func liveNetwork() -> Network? {
        guard let network = self.network, !network.requestGate.closed else {
            self.dropChallenge()
            self.end(.failed(.failed))
            return nil
        }
        return network
    }

    /// Runs one step. An answer after the flow moved on is dropped. Its own disposable is in `workDisposable` before it
    /// starts, so a step that answers at once and starts the next one keeps that one.
    private func run<T>(_ signal: Signal<T, MTRpcError>, generation: Int, next: @escaping (T) -> Void, error: @escaping (String) -> Void) {
        let disposable = MetaDisposable()
        self.workDisposable.set(disposable)
        disposable.set((signal
        |> deliverOn(self.queue)).start(next: { [weak self] value in
            guard let self, self.generation == generation else {
                return
            }
            next(value)
        }, error: { [weak self] rpcError in
            guard let self, self.generation == generation else {
                return
            }
            let text: String = rpcError.errorDescription ?? ""
            if text == "ACCOUNT_REMOVED" {
                self.dropChallenge()
                self.end(.failed(.failed))
                return
            }
            Logger.shared.log("SimBind", "flow: error \(rpcError.errorCode) \(text)")
            self.context?.diagnostics?.record(.callFailed(error: text))
            error(text)
        }))
    }

    /// The iOS check, interactive (a tap started the flow).
    private func check(generation: Int, trigger: SimReportTrigger, _ completion: @escaping (SimCheckObservation) -> Void) {
        guard let checker = currentSimStatusChecker(), checker.isAvailable else {
            Logger.shared.log("SimBind", "flow: no SIM check on this device")
            self.end(.failed(.unsupportedHere))
            return
        }
        guard let postbox = self.postbox else {
            self.end(.failed(.failed))
            return
        }
        let snapshot = self.context?.diagnostics?.snapshot()
        let checkStart = CFAbsoluteTimeGetCurrent()
        let accountPeerId = self.accountPeerId
        let signal = postbox.transaction { transaction -> String? in
            return (transaction.getPeer(accountPeerId) as? TelegramUser)?.phone
        }
        |> mapToSignal { phone -> Signal<SimCheckObservation?, NoError> in
            guard let phone, !phone.isEmpty else {
                return .single(nil)
            }
            return checker.check(phoneNumber: phone, interactive: true)
            |> take(1)
            |> map { observation -> SimCheckObservation? in
                return observation
            }
        }
        self.run(signal |> castError(MTRpcError.self), generation: generation, next: { [weak self] observation in
            guard let observation else {
                Logger.shared.log("SimBind", "flow: no phone number")
                self?.end(.failed(.failed))
                return
            }
            if let self, let snapshot {
                // A later check of the same flow (a new nonce's) replaces it.
                self.pendingCheck = (SimDiagnosticCheck(trigger: trigger, observation: observation, durationMs: simDiagnosticDurationMs(since: checkStart)), snapshot)
            }
            completion(observation)
        }, error: { _ in
        })
    }

    private func allocate(generation: Int, _ completion: @escaping (Int64) -> Void) {
        guard let context = self.context, let postbox = self.postbox else {
            self.end(.failed(.failed))
            return
        }
        let signal = allocateSimBindSeq(postbox: postbox, freshLastSeq: context.lastFreshState?.lastSeq, nowMilliseconds: Int64(context.now() * 1000.0))
        self.run(signal |> castError(MTRpcError.self), generation: generation, next: completion, error: { _ in
        })
    }

    /// Sends a binding or report call. Its answer's state (or, without one, a probe's) goes to `completion`, nil when
    /// none came.
    private func send(_ function: (FunctionDescription, Buffer, DeserializeFunctionResponse<Api.Updates>), generation: Int, completion: @escaping (SimBindState?) -> Void, failure: @escaping (String) -> Void) {
        guard let network = self.liveNetwork() else {
            return
        }
        self.run(network.request(function, automaticFloodWait: false), generation: generation, next: { [weak self] updates in
            guard let self, let context = self.context else {
                return
            }
            context.reporter?.lastAnswerAt = Int32(clamping: Int64(context.now()))
            if let state = context.applyAnswer(updates, source: "flow") {
                // Applying it may have ended the flow (a polling flow made main device).
                if self.generation == generation {
                    completion(state)
                }
            } else {
                self.probe(generation: generation, completion)
            }
        }, error: failure)
    }

    private func probe(generation: Int, _ completion: @escaping (SimBindState?) -> Void) {
        guard let context = self.context else {
            self.end(.failed(.failed))
            return
        }
        self.run(context.probeState(reason: "flow") |> castError(MTRpcError.self), generation: generation, next: completion, error: { _ in
        })
    }
}
