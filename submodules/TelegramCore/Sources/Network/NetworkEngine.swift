import Foundation
import SwiftSignalKit
import MtProtoKit

/// The MTProto implementation that carries a `Network`'s sessions.
public enum NetworkEngineKind: String, Codable, Equatable {
    case mtProtoKit
    case rust
}

/// Per-request transport options.
public struct NetworkEngineRequestOptions: Equatable {
    /// When a request with `expectedResponseSize >= 512 KB` is cancelled while it is in flight,
    /// the session is reset so that the large response is not downloaded.
    public var expectedResponseSize: Int32
    /// When set, a pending request that sees no transport activity for 5 seconds triggers a
    /// secure transport reset and a new transport transaction.
    public var needsTimeoutTimer: Bool
    /// The launch lead (launch sync time, Part 3): the account's first sync request of the process. On a main session
    /// told to await it (`NetworkEngineSession.awaitLaunchLead`), nothing else goes until its round ends. Rust only.
    public var isLaunchLead: Bool
    
    public init(expectedResponseSize: Int32 = 0, needsTimeoutTimer: Bool = false, isLaunchLead: Bool = false) {
        self.expectedResponseSize = expectedResponseSize
        self.needsTimeoutTimer = needsTimeoutTimer
        self.isLaunchLead = isLaunchLead
    }
}

/// Snapshot of the per-request error state passed to `NetworkEngineRequest.shouldContinueAfterError`.
/// The underlying state is cumulative for the lifetime of a request: a value set by an earlier
/// error (for example `floodWaitSeconds`) is still present when a later error is reported.
public struct NetworkEngineErrorContext: Equatable {
    public var floodWaitSeconds: Int
    public var floodWaitErrorText: String?
    public var internalServerErrorCount: Int
    
    public init(floodWaitSeconds: Int, floodWaitErrorText: String?, internalServerErrorCount: Int) {
        self.floodWaitSeconds = floodWaitSeconds
        self.floodWaitErrorText = floodWaitErrorText
        self.internalServerErrorCount = internalServerErrorCount
    }
}

/// Metadata of the message that completed a request.
public struct NetworkEngineResponseInfo: Equatable {
    /// Server time of the response message, in seconds since 1970.
    public var timestamp: Double
    /// Network the response arrived on: 0 means wifi or other, any other value means cellular.
    public var networkType: Int32
    /// Seconds between sending the request and receiving the response, or 0 when unknown.
    public var duration: Double
    /// The message ids the request went out under, over every engine session it was in (a message sent again
    /// under the same id counts once). More than one: the server may have run it more than once. Meaningful on a
    /// success; an engine reports 1 when it does not know.
    public var transmissions: Int
    /// The message id the answer is for: the send whose execution the answer is. 0 when the engine does not know.
    public var answeredMessageId: Int64
    /// The message id the answered send's `invokeAfterMsg` named, the request it depends on
    /// (`NetworkEngineRequest.dependsOn`): the server ran this send after that message's execution. 0 when it carried
    /// none, or when the engine cannot tell which one its message id went out with.
    public var chainedToMessageId: Int64

    public init(timestamp: Double, networkType: Int32, duration: Double, transmissions: Int = 1, answeredMessageId: Int64 = 0, chainedToMessageId: Int64 = 0) {
        self.timestamp = timestamp
        self.networkType = networkType
        self.duration = duration
        self.transmissions = transmissions
        self.answeredMessageId = answeredMessageId
        self.chainedToMessageId = chainedToMessageId
    }
}

/// A successful response. `result` is the value returned by `NetworkEngineRequest.parse`.
public struct NetworkEngineResponse {
    public let result: Any
    public let info: NetworkEngineResponseInfo
    
    public init(result: Any, info: NetworkEngineResponseInfo) {
        self.result = result
        self.info = info
    }
}

/// A failed request. `error` carries the `rpc_error` code and text exactly as received,
/// or an error synthesized by the engine (for example `500 TL_PARSING_ERROR`).
public struct NetworkEngineRequestFailure: Error {
    public let error: MTRpcError
    public let info: NetworkEngineResponseInfo
    
    public init(error: MTRpcError, info: NetworkEngineResponseInfo) {
        self.error = error
        self.info = info
    }
}

/// One RPC call. Built by TelegramCore and executed by a `NetworkEngineRequestService`.
public final class NetworkEngineRequest {
    /// The TL-serialized API function. Opaque to the engine.
    public let payload: Data
    /// Description used for logging. Also the carrier of the dependency tag read by `dependsOn`.
    public let metadata: WrappedRequestMetadata
    /// Short description used for logging.
    public let shortMetadata: WrappedRequestShortMetadata
    /// Parses the body of `rpc_result` (after gzip unwrapping). A nil result must complete the
    /// request with `500 TL_PARSING_ERROR` and clear the auth key's `apiInitializationHash`.
    public let parse: (Data) -> Any?
    public let options: NetworkEngineRequestOptions
    /// When set, the request is sent wrapped in `invokeAfterMsg` pointing at the latest earlier
    /// pending request whose metadata this closure accepts.
    public let dependsOn: ((WrappedRequestMetadata) -> Bool)?
    /// When set, a quick ack is requested for the request and this closure is called when it arrives.
    public let acknowledged: (() -> Void)?
    /// When set, called with the receive progress of the response packet and the packet length.
    public let progress: ((Float, Int) -> Void)?
    private let shouldContinueAfterErrorImpl: (NetworkEngineErrorContext) -> Bool
    private let completedImpl: (Result<NetworkEngineResponse, NetworkEngineRequestFailure>) -> Void
    /// The message ids it went out under in the engine sessions it moved from (`networkEngineMove`), added to its
    /// answer's `transmissions`. Written before the move adds it to the next service.
    private(set) var transmissionsBeforeMove: Int = 0
    /// Set on a launch lead by the switching wrapper, which carries the wait to a replacement session until it is
    /// called: once, at the request's completion.
    var launchLeadEnded: (() -> Void)?
    /// Set by `NetworkTelemetry` before the request reaches an engine, and only read afterwards.
    var telemetry: NetworkTelemetry?
    var telemetryInfo: NetworkTelemetryRequestInfo?
    var telemetryProgress = NetworkTelemetryRequestProgress()
    
    init(
        payload: Data,
        metadata: WrappedRequestMetadata,
        shortMetadata: WrappedRequestShortMetadata,
        parse: @escaping (Data) -> Any?,
        options: NetworkEngineRequestOptions,
        shouldContinueAfterError: @escaping (NetworkEngineErrorContext) -> Bool,
        dependsOn: ((WrappedRequestMetadata) -> Bool)?,
        acknowledged: (() -> Void)?,
        progress: ((Float, Int) -> Void)?,
        completed: @escaping (Result<NetworkEngineResponse, NetworkEngineRequestFailure>) -> Void
    ) {
        self.payload = payload
        self.metadata = metadata
        self.shortMetadata = shortMetadata
        self.parse = parse
        self.options = options
        self.shouldContinueAfterErrorImpl = shouldContinueAfterError
        self.dependsOn = dependsOn
        self.acknowledged = acknowledged
        self.progress = progress
        self.completedImpl = completed
    }
    
    /// A request an engine sends on its own behalf, outside `Network` (an authorization transfer it runs
    /// for `MTContext`): logged as `name`, no dependency, no quick ack, no progress.
    public convenience init(
        payload: Data,
        name: String,
        parse: @escaping (Data) -> Any?,
        shouldContinueAfterError: @escaping (NetworkEngineErrorContext) -> Bool,
        completed: @escaping (Result<NetworkEngineResponse, NetworkEngineRequestFailure>) -> Void
    ) {
        self.init(
            payload: payload,
            metadata: WrappedRequestMetadata(metadata: name, tag: nil),
            shortMetadata: WrappedRequestShortMetadata(shortMetadata: name),
            parse: parse,
            options: NetworkEngineRequestOptions(),
            shouldContinueAfterError: shouldContinueAfterError,
            dependsOn: nil,
            acknowledged: nil,
            progress: nil,
            completed: completed
        )
    }
    
    /// Asked on `FLOOD_WAIT_X`, `FLOOD_PREMIUM_WAIT_X` and `500`/`-500` errors. `true` retries the
    /// request after the wait (2 seconds for server errors), `false` completes it with the error.
    public func shouldContinueAfterError(_ context: NetworkEngineErrorContext) -> Bool {
        let result = self.shouldContinueAfterErrorImpl(context)
        if let telemetry = self.telemetry {
            telemetry.errorHandled(request: self, context: context, retried: result)
        }
        return result
    }
    
    /// Called by the engine exactly once, unless the request is cancelled first.
    public func completed(_ result: Result<NetworkEngineResponse, NetworkEngineRequestFailure>) {
        if let launchLeadEnded = self.launchLeadEnded {
            self.launchLeadEnded = nil
            launchLeadEnded()
        }
        var result = result
        if self.transmissionsBeforeMove != 0 {
            switch result {
            case let .success(response):
                var info = response.info
                info.transmissions += self.transmissionsBeforeMove
                result = .success(NetworkEngineResponse(result: response.result, info: info))
            case let .failure(failure):
                var info = failure.info
                info.transmissions += self.transmissionsBeforeMove
                result = .failure(NetworkEngineRequestFailure(error: failure.error, info: info))
            }
        }
        if let telemetry = self.telemetry, let info = self.telemetryInfo {
            telemetry.completed(request: self, info: info, result: result)
        }
        self.completedImpl(result)
    }
    
    fileprivate func addTransmissionsBeforeMove(_ transmissions: Int) {
        self.transmissionsBeforeMove += transmissions
    }

    deinit {
        if let telemetry = self.telemetry, let info = self.telemetryInfo, !self.telemetryProgress.finished {
            telemetry.released(request: self, info: info)
        }
    }
}

/// The id every request gets when its `WrappedRequestMetadata` is made (launch sync time, Part 2), unique in the
/// process: a session reset names the requests it leaves valid by it (`NetworkSessionResetValidRequests`).
public struct NetworkRequestId: Hashable, CustomStringConvertible {
    public let value: Int64

    public init(value: Int64) {
        self.value = value
    }

    public var description: String {
        return "\(self.value)"
    }
}

/// The requests a session reset leaves valid: each was still pending in the engine when it read the session change (no
/// answer received; sent or not), so it will be answered from the new session (the new session accepted it, the engine
/// resends it, or it has not gone out yet). A request whose answer the engine had received is never listed; neither is
/// one the engine did not hold yet. `none` for a reset that names nothing (`updatesTooLong`, a lost update stream).
public struct NetworkSessionResetValidRequests: Equatable {
    public let ids: Set<NetworkRequestId>

    public init(ids: Set<NetworkRequestId>) {
        self.ids = ids
    }

    public static let none = NetworkSessionResetValidRequests(ids: Set())

    public func contains(_ id: NetworkRequestId) -> Bool {
        return self.ids.contains(id)
    }
}

/// Receiver of non-RPC messages pushed by the server on a session.
public protocol NetworkEngineUpdateSink: AnyObject {
    /// The session was reset on either side (a new client session, or `new_session_created`).
    /// Updates may have been lost, so the receiver must resynchronize. `valid` lists the requests the reset leaves valid
    /// (`NetworkSessionResetValidRequests`).
    func networkSessionDidReset(valid: NetworkSessionResetValidRequests)
    /// A parsed message that is not an MTProto service message or an `rpc_result`, in receive
    /// order. `message` is the value produced by `MTContext.serialization.parseMessage`.
    func networkSessionDidReceive(message: Any)
}

public struct NetworkEngineConnectionState: Equatable {
    public var isNetworkAvailable: Bool
    public var isConnected: Bool
    public var isUpdatingConnectionContext: Bool
    public var isPerformingServiceTasks: Bool
    public var proxyAddress: String?
    public var proxyHasConnectionIssues: Bool
    
    public init(isNetworkAvailable: Bool, isConnected: Bool, isUpdatingConnectionContext: Bool, isPerformingServiceTasks: Bool, proxyAddress: String?, proxyHasConnectionIssues: Bool) {
        self.isNetworkAvailable = isNetworkAvailable
        self.isConnected = isConnected
        self.isUpdatingConnectionContext = isUpdatingConnectionContext
        self.isPerformingServiceTasks = isPerformingServiceTasks
        self.proxyAddress = proxyAddress
        self.proxyHasConnectionIssues = proxyHasConnectionIssues
    }
}

/// Events of the main session. Worker sessions are created without a delegate.
public protocol NetworkEngineSessionDelegate: AnyObject {
    /// A `401` other than `SESSION_PASSWORD_NEEDED` and `AUTH_KEY_PERM_EMPTY` on the main session.
    /// This logs the account out irreversibly.
    func networkSessionAuthorizationRequired()
    /// Any `406` error.
    func networkSessionSoftAuthReset()
    func networkSessionConnectionStateChanged(_ state: NetworkEngineConnectionState)
}

/// Request scheduler of a session.
///
/// `Network` keeps a strong reference to its request service inside every cold request signal.
/// A request service must therefore not keep the session's connection alive by itself: once the
/// session is released, `add` must be a no-op whose request never completes.
public protocol NetworkEngineRequestService: AnyObject {
    /// Submits a request from any thread without blocking. Disposing the returned disposable
    /// cancels the request; it is safe from any thread, at any time, also after the session is gone.
    /// No callback of the request may run after its cancellation has been processed.
    /// Returns `EmptyDisposable` exactly when the request is refused and will never complete (its
    /// session is gone); `NetworkTelemetry` records such a request as dropped.
    func add(_ request: NetworkEngineRequest) -> Disposable
}

/// One MTProto session (one session id, one transport) to one datacenter.
public protocol NetworkEngineSession: AnyObject {
    var datacenterId: Int { get }
    var requestService: NetworkEngineRequestService { get }
    /// Sessions are created paused. Pausing drops the transport; resuming reconnects.
    func setPaused(_ paused: Bool)
    /// The user is actively using the account (app in the foreground, primary account). An engine
    /// may use it to choose keepalive timing. Sessions start offline; `Network` applies its current
    /// value right after creating a session.
    func setOnline(_ online: Bool)
    /// The launch gate (launch sync time, Part 3): from now on the session sends nothing but the request marked
    /// `isLaunchLead` (and its key's bind) until that request's first answer, its cancel, 10 s after it first went
    /// out, or 5 s from now with none marked. `Network` calls it right after creating an authorized main-app
    /// account's main session. Engines without the gate (MtProtoKit) do nothing; wrappers forward it.
    func awaitLaunchLead()
    func addUpdateSink(_ sink: NetworkEngineUpdateSink)
    /// Tears a worker session down. The main session is never stopped explicitly.
    func stop()
    /// Moves every request that has not completed to `service` without running any of them twice (a
    /// live engine switch), as if it had been added there: the session never calls back for a moved
    /// request, and disposing the disposable `add` returned for it cancels it on `service`. A request
    /// that never reached the server moves at once (after what is left of a flood wait it was serving);
    /// one the server may have stays until its answer comes, which completes it as usual, for `deadline`
    /// seconds at most (an engine may extend it while answers keep arriving, to 30 s), and then follows
    /// `networkEngineReleaseDecision`. Requests added to the session afterwards move at once.
    /// `completion` runs once nothing is left; the session is then stopped.
    func movePendingRequests(to service: NetworkEngineRequestService, deadline: Double, completion: @escaping () -> Void)
    /// Calls `observer` whenever the engine gives up on one of the session's connections. Engines
    /// that cannot tell why need not call it.
    func observeConnectionDrops(_ observer: @escaping (NetworkEngineConnectionDrop) -> Void)
    /// What the session heard from the server lately, for the local health check
    /// (`NetworkLivenessMonitor`); nil from engines that do not tell, which the check never judges.
    func serverActivity(_ reply: @escaping (NetworkEngineServerActivity?) -> Void)
}

public extension NetworkEngineSession {
    func observeConnectionDrops(_ observer: @escaping (NetworkEngineConnectionDrop) -> Void) {
    }

    func serverActivity(_ reply: @escaping (NetworkEngineServerActivity?) -> Void) {
        reply(nil)
    }
}

/// What a session heard from the server lately, in seconds of a clock that also runs while the device
/// sleeps (the Rust bridge's monotonic clock).
public struct NetworkEngineServerActivity: Equatable {
    /// Since the server last sent the session anything (an answer, an update, a pong, a bind's answer);
    /// nil if it never did.
    public var silentFor: Double?
    /// How long the session has had requests waiting for answers without a break; nil while none waits.
    public var waitingFor: Double?
    /// The session's connection is up and the server answered on it.
    public var connected: Bool

    public init(silentFor: Double?, waitingFor: Double?, connected: Bool) {
        self.silentFor = silentFor
        self.waitingFor = waitingFor
        self.connected = connected
    }
}

/// What a session that hands its requests over to another (`movePendingRequests`) does with one it let go.
public enum NetworkEngineReleaseDecision: Equatable {
    /// Send it on the other session, after this many seconds.
    case move(after: Double)
    /// Complete it with `networkEngineSwitchedError`.
    case fail
}

/// The error a request fails with when it may have run under the session it was on and its policy
/// does not allow running it again: `500 ENGINE_SWITCHED`, as `500 TEMP_KEY_ROTATED` after a key
/// rotation.
public let networkEngineSwitchedError: MTRpcError = MTRpcError(errorCode: 500, errorDescription: "ENGINE_SWITCHED")

/// A request that never reached the server moves, after what is left of the wait it was serving. One
/// that may have reached it moves only if `allowsServerError` (the request's
/// `shouldContinueAfterError` with one more internal server error) allows it: the server may have run it
/// and its answer is lost with the old session.
public func networkEngineReleaseDecision(mayHaveRun: Bool, retryAfter: Double, allowsServerError: () -> Bool) -> NetworkEngineReleaseDecision {
    if !mayHaveRun {
        return .move(after: retryAfter.isFinite ? max(0.0, retryAfter) : 0.0)
    }
    return allowsServerError() ? .move(after: 0.0) : .fail
}

/// Adds `request` to `service` now, or after `delay` seconds. The returned disposable cancels it in
/// either case; disposed before the delay ends, the request never reaches `service`. `transmissions`: the message
/// ids it already went out under (at least 1 when it may have reached the server), added to its answer's.
public func networkEngineMove(_ request: NetworkEngineRequest, to service: NetworkEngineRequestService, after delay: Double, transmissions: Int = 0) -> Disposable {
    request.addTransmissionsBeforeMove(transmissions)
    if !(delay > 0.0) {
        return service.add(request)
    }
    let cancelled = Atomic<Bool>(value: false)
    let moved = MetaDisposable()
    Queue.concurrentDefaultQueue().after(delay, {
        if cancelled.with({ $0 }) {
            return
        }
        moved.set(service.add(request))
    })
    return ActionDisposable {
        let _ = cancelled.swap(true)
        moved.dispose()
    }
}

/// A connection the engine gave up on: which of its checks decided, whether the session had taken
/// a packet from it, and seconds since it started connecting.
public struct NetworkEngineConnectionDrop: Equatable {
    public var reason: String
    public var answered: Bool
    public var age: Double

    public init(reason: String, answered: Bool, age: Double) {
        self.reason = reason
        self.answered = answered
        self.age = age
    }
}

public enum NetworkEngineSessionRole: Equatable {
    /// The account's session to its master datacenter: receives updates and drives the connection status.
    case main
    /// A download or upload session. For a foreign datacenter that is not a CDN, the session
    /// imports the authorization from `masterDatacenterId` and re-imports it after a `401`.
    case worker(masterDatacenterId: Int, isMedia: Bool, isCdn: Bool)
}

/// Creates sessions bound to one `MTContext`, which stays the owner of configuration and
/// persisted state (auth keys, salts, tokens, addresses, time difference).
public protocol NetworkEngine: AnyObject {
    var kind: NetworkEngineKind { get }
    /// `delegate` is held weakly and must be set before the session can report anything.
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession
    /// The engine carries the network from now on: it may take over what `MTContext` does on the network
    /// besides sessions (making auth keys, transferring authorizations). Called once when the network
    /// starts on it and whenever a live switch moves the network to it.
    func activate()
    /// The network moved to another engine: what `activate` took over goes back to `MTContext`'s own.
    func deactivate()
    /// A name for the network the device is on now (no address in it), which the local health check
    /// rate-limits its probes by; nil when the engine cannot tell.
    func networkIdentity() -> String?
}

public extension NetworkEngine {
    func activate() {
    }

    func deactivate() {
    }

    func networkIdentity() -> String? {
        return nil
    }
}

/// Supplies an alternative engine. Passed through `NetworkInitializationArguments`, so a process
/// that does not pass one (extensions) stays on MtProtoKit.
public protocol NetworkEngineFactory {
    /// Returns nil when the engine cannot serve this context (for example an unsupported proxy
    /// configuration); the network then uses MtProtoKit. The TCP connection factory to use is
    /// `context.makeTcpConnectionInterface`, which changes when the proxy changes.
    func makeEngine(context: MTContext, isAppExtension: Bool) -> NetworkEngine?
    /// The engine carries WEB proxies itself; otherwise the network moves to MtProtoKit while one is on.
    var supportsWebProxy: Bool { get }
}

public extension NetworkEngineFactory {
    var supportsWebProxy: Bool {
        return false
    }
}
