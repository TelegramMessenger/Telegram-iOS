import Foundation
import SwiftSignalKit
import MtProtoKit
@testable import TelegramApi
@testable import TelegramCore

/// What `ScriptedServer` does with one request.
enum ScriptedAnswer {
    /// Succeeds with `value`, which must be exactly the function's result type: `Api.updates.Difference`
    /// for `updates.getDifference`, `Api.updates.State` for `updates.getState`, `Api.Bool` for
    /// `help.test`, `[Api.User]` for `users.getUsers`. It reaches `Network` as `BoxedMessage(value)`,
    /// which is what `request.parse` returns and what both engines hand over as the response.
    /// A value of another type completes the request with `500 TL_VERIFICATION_ERROR` in
    /// `Network.request`, which `retryRequest` retries.
    case result(Any)
    /// Fails with this `rpc_error`, as an engine reports it once the request's own error policy
    /// (`shouldContinueAfterError`) stopped waiting. Flood waits are not emulated.
    case error(code: Int32, text: String)
    /// Stays pending until `release(_:with:)` answers it or its subscriber disposes it.
    case hold
}

/// One request, as `Network` handed it to the engine.
struct ScriptedRequest {
    /// Position in the server's log, from 0.
    let index: Int
    /// The API method: `FunctionDescription.name`, for example `"updates.getDifference"`.
    let name: String
    /// The boxed function exactly as `Network` serialized it (`data.1.makeData()`), without the
    /// `invokeWithLayer`/`initConnection` wrapper an engine adds. Compare it with
    /// `Api.functions.….1.makeData()` to check every argument.
    let payload: Data
    let metadata: WrappedRequestMetadata

    /// The logger's rendering with arguments (`updates.getDifference(flags: 0, pts: 10, …)`). Redacts
    /// what `Serialization.swift` lists while `Logger.shared.redactSensitiveData` is set.
    var arguments: String {
        return self.metadata.description
    }
}

/// A fake engine whose one main session is the server: it records every request in order, answers
/// from a per-test script and pushes updates through the real `NetworkEngineUpdateSink`.
///
/// Threading follows the real engines. MtProtoKit completes requests and calls its sinks on MTProto's
/// serial queue; the Rust engine on its session queue (`org.telegram.MTProtoRust.session`). Neither
/// ever completes a request inside `add`, and `Network.request` does not hop: it calls
/// `subscriber.putNext` on whatever thread `completed` runs, and callers `deliverOn` themselves. So
/// every completion and every sink call here leaves on `engineQueue`, in the order it was scheduled,
/// always through a real dispatch (`justDispatch`, never `Queue.async`, which runs inline on the
/// target queue).
final class ScriptedServer: NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    typealias Handler = (NetworkEngineRequest) -> ScriptedAnswer

    private final class Entry {
        let request: NetworkEngineRequest
        let index: Int
        let name: String

        init(request: NetworkEngineRequest, index: Int, name: String) {
            self.request = request
            self.index = index
            self.name = name
        }
    }

    private final class WorkerSession: NetworkEngineSession, NetworkEngineRequestService {
        let datacenterId: Int
        private weak var server: ScriptedServer?

        init(datacenterId: Int, server: ScriptedServer) {
            self.datacenterId = datacenterId
            self.server = server
        }

        var requestService: NetworkEngineRequestService {
            return self
        }

        func setPaused(_ paused: Bool) {
        }

        func setOnline(_ online: Bool) {
        }

        func addUpdateSink(_ sink: NetworkEngineUpdateSink) {
        }

        func stop() {
        }

        func movePendingRequests(to service: NetworkEngineRequestService, deadline: Double, completion: @escaping () -> Void) {
            completion()
        }

        /// Recorded and never answered: state sync has no business on a download or upload session.
        func add(_ request: NetworkEngineRequest) -> Disposable {
            self.server?.noteWorkerRequest(request, datacenterId: self.datacenterId)
            return ActionDisposable {
            }
        }
    }

    let kind: NetworkEngineKind = .mtProtoKit
    let datacenterId: Int
    let engineQueue = Queue(name: "ScriptedServer.engine")

    // Guarded by `condition`.
    private let condition = NSCondition()
    private var log: [ScriptedRequest] = []
    private var oneShotHandlers: [String: [Handler]] = [:]
    private var persistentHandlers: [String: Handler] = [:]
    private var unscriptedIndices: [Int] = []
    private var cancelledIndices: [Int] = []
    private var workerLog: [(datacenterId: Int, name: String)] = []
    private var sinks: [NetworkEngineUpdateSink] = []
    private var droppedPushCount = 0
    private var pausedValue: Bool?
    private var onlineValue: Bool?
    private weak var delegate: NetworkEngineSessionDelegate?

    // Owned by `engineQueue`.
    private var held: [Entry] = []

    init(datacenterId: Int = 2) {
        self.datacenterId = datacenterId
    }

    // MARK: - Script

    /// Answers the next request named `name` that no earlier `on` registration answered. Registrations
    /// for one name are used in order and each answers one request, so "fail once, then succeed" is two
    /// calls. `retryRequest` re-sends a failed `getDifference`/`getState` after 0.2 s and more, and
    /// that retry is a new request here.
    func on(_ name: String, _ answer: @escaping Handler) {
        self.condition.lock()
        self.oneShotHandlers[name, default: []].append(answer)
        self.condition.unlock()
    }

    func on(_ name: String, _ answer: ScriptedAnswer) {
        self.on(name, { _ in answer })
    }

    /// Answers every request named `name` that no `on` registration is left for.
    func always(_ name: String, _ answer: @escaping Handler) {
        self.condition.lock()
        self.persistentHandlers[name] = answer
        self.condition.unlock()
    }

    // MARK: - Observation

    var requests: [ScriptedRequest] {
        self.condition.lock()
        defer {
            self.condition.unlock()
        }
        return self.log
    }

    var requestNames: [String] {
        return self.requests.map { $0.name }
    }

    /// Requests that arrived with no answer scripted; they are held, so a test sees them here instead
    /// of in a retry loop.
    var unscripted: [ScriptedRequest] {
        self.condition.lock()
        defer {
            self.condition.unlock()
        }
        return self.unscriptedIndices.map { self.log[$0] }
    }

    /// Indices of requests whose subscriber disposed them while they were held.
    var cancelled: [Int] {
        self.condition.lock()
        defer {
            self.condition.unlock()
        }
        return self.cancelledIndices
    }

    var workerRequests: [(datacenterId: Int, name: String)] {
        self.condition.lock()
        defer {
            self.condition.unlock()
        }
        return self.workerLog
    }

    var droppedPushes: Int {
        self.condition.lock()
        defer {
            self.condition.unlock()
        }
        return self.droppedPushCount
    }

    var isPaused: Bool? {
        self.condition.lock()
        defer {
            self.condition.unlock()
        }
        return self.pausedValue
    }

    /// Names of the requests held right now, oldest first. Waits for what `engineQueue` already has.
    var heldNames: [String] {
        var result: [String] = []
        self.engineQueue.sync {
            result = self.held.map { $0.name }
        }
        return result
    }

    /// Blocks until `count` requests named `name` have arrived, or `timeout` passes.
    @discardableResult
    func waitForRequest(_ name: String, count: Int = 1, timeout: Double = 5.0) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        self.condition.lock()
        defer {
            self.condition.unlock()
        }
        while self.log.filter({ $0.name == name }).count < count {
            if !self.condition.wait(until: deadline) {
                return self.log.filter({ $0.name == name }).count >= count
            }
        }
        return true
    }

    /// Blocks until a sink is registered (`AccountStateManager.reset()` does it on its queue).
    @discardableResult
    func waitForUpdateSink(timeout: Double = 5.0) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        self.condition.lock()
        defer {
            self.condition.unlock()
        }
        while self.sinks.isEmpty {
            if !self.condition.wait(until: deadline) {
                return !self.sinks.isEmpty
            }
        }
        return true
    }

    /// Returns once everything already scheduled on `engineQueue` (answers, pushes) has been handed to
    /// `Network` and the sinks. What the receivers then dispatch elsewhere is not waited for.
    func flush() {
        self.engineQueue.sync {
        }
    }

    /// For `tearDown`: forgets every held request without answering it. A held request keeps its
    /// subscriber chain alive, and with it the `Network`, the `MTContext` and whatever Postbox the
    /// chain captured.
    func dropHeld() {
        self.engineQueue.sync {
            self.held.removeAll()
        }
    }

    // MARK: - Control

    /// Answers the oldest held request named `name`. False when none is held.
    @discardableResult
    func release(_ name: String, with answer: ScriptedAnswer) -> Bool {
        var found = false
        self.engineQueue.sync {
            guard let index = self.held.firstIndex(where: { $0.name == name }) else {
                return
            }
            let entry = self.held.remove(at: index)
            found = true
            self.deliver(answer, to: entry)
        }
        return found
    }

    /// Pushes `updates` as a server message on the main session, after every answer scheduled so far.
    func push(_ updates: Api.Updates) {
        let message = BoxedMessage(updates)
        self.engineQueue.justDispatch {
            let sinks = self.currentSinks()
            if sinks.isEmpty {
                self.condition.lock()
                self.droppedPushCount += 1
                self.condition.unlock()
                return
            }
            for sink in sinks {
                sink.networkSessionDidReceive(message: message)
            }
        }
    }

    /// Pushes `updates` synchronously on the CALLER's thread, bypassing `engineQueue`. Only for a test
    /// that must land a push at an exact point of the state manager's operation queue: called from a
    /// callback that runs on the manager's queue (an event pipe), `UpdateMessageService` hands the
    /// groups to `addUpdateGroups`, whose `queue.async` then runs inline (Queue.swift:60-66), so the
    /// groups join the queue before that callback returns. Real engines never do this; use `push` for
    /// everything else.
    func pushInline(_ updates: Api.Updates) {
        let message = BoxedMessage(updates)
        let sinks = self.currentSinks()
        if sinks.isEmpty {
            self.condition.lock()
            self.droppedPushCount += 1
            self.condition.unlock()
            return
        }
        for sink in sinks {
            sink.networkSessionDidReceive(message: message)
        }
    }

    /// The session was reset on either side (`new_session_created`): `UpdateMessageService` turns it
    /// into a `[.reset]` group.
    func pushSessionReset() {
        self.engineQueue.justDispatch {
            for sink in self.currentSinks() {
                sink.networkSessionDidReset()
            }
        }
    }

    func reportConnectionState(_ state: NetworkEngineConnectionState) {
        self.engineQueue.justDispatch {
            self.currentDelegate()?.networkSessionConnectionStateChanged(state)
        }
    }

    // MARK: - NetworkEngine

    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession {
        switch role {
        case .main:
            self.condition.lock()
            self.delegate = delegate
            self.condition.unlock()
            return self
        case .worker:
            return WorkerSession(datacenterId: datacenterId, server: self)
        }
    }

    // MARK: - NetworkEngineSession

    var requestService: NetworkEngineRequestService {
        return self
    }

    /// Recorded only. A real engine holds requests while paused; `Network` pauses the main session
    /// right after it is made (`shouldKeepConnection` starts false), so a test that wants a faithful
    /// app sets `network.shouldKeepConnection.set(.single(true))`.
    func setPaused(_ paused: Bool) {
        self.condition.lock()
        self.pausedValue = paused
        self.condition.unlock()
    }

    func setOnline(_ online: Bool) {
        self.condition.lock()
        self.onlineValue = online
        self.condition.unlock()
    }

    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {
        self.condition.lock()
        self.sinks.append(sink)
        self.condition.broadcast()
        self.condition.unlock()
    }

    func stop() {
    }

    /// Only a live engine switch calls this (macOS `SwitchingNetworkEngine`); held requests move as
    /// if added to `service`.
    func movePendingRequests(to service: NetworkEngineRequestService, deadline: Double, completion: @escaping () -> Void) {
        self.engineQueue.justDispatch {
            let moved = self.held
            self.held.removeAll()
            for entry in moved {
                let _ = service.add(entry.request)
            }
            completion()
        }
    }

    // MARK: - NetworkEngineRequestService

    func add(_ request: NetworkEngineRequest) -> Disposable {
        let name = request.shortMetadata.functionName ?? request.shortMetadata.description
        self.condition.lock()
        let index = self.log.count
        self.log.append(ScriptedRequest(index: index, name: name, payload: request.payload, metadata: request.metadata))
        let handler: Handler?
        if var queued = self.oneShotHandlers[name], !queued.isEmpty {
            handler = queued.removeFirst()
            self.oneShotHandlers[name] = queued
        } else {
            handler = self.persistentHandlers[name]
        }
        if handler == nil {
            self.unscriptedIndices.append(index)
        }
        let entry = Entry(request: request, index: index, name: name)
        // Scheduled under the lock: a test that saw this request in the log and then calls
        // `release` is ordered after it on `engineQueue`.
        self.engineQueue.justDispatch {
            self.deliver(handler?(request) ?? .hold, to: entry)
        }
        self.condition.broadcast()
        self.condition.unlock()

        return ActionDisposable { [weak self] in
            self?.cancel(entry)
        }
    }

    // MARK: - Private

    /// On `engineQueue`.
    private func deliver(_ answer: ScriptedAnswer, to entry: Entry) {
        let info = NetworkEngineResponseInfo(timestamp: 0.0, networkType: 0, duration: 0.0)
        switch answer {
        case .hold:
            self.held.append(entry)
        case let .result(value):
            entry.request.completed(.success(NetworkEngineResponse(result: BoxedMessage(value), info: info)))
        case let .error(code, text):
            entry.request.completed(.failure(NetworkEngineRequestFailure(error: MTRpcError(errorCode: code, errorDescription: text), info: info)))
        }
    }

    /// Processed on `engineQueue`, so no completion runs after it: an answer scheduled before the
    /// cancellation may still be delivered, as with a real engine whose answer arrived first.
    private func cancel(_ entry: Entry) {
        self.engineQueue.async {
            guard let index = self.held.firstIndex(where: { $0 === entry }) else {
                return
            }
            self.held.remove(at: index)
            self.condition.lock()
            self.cancelledIndices.append(entry.index)
            self.condition.unlock()
        }
    }

    fileprivate func noteWorkerRequest(_ request: NetworkEngineRequest, datacenterId: Int) {
        let name = request.shortMetadata.functionName ?? request.shortMetadata.description
        self.condition.lock()
        self.workerLog.append((datacenterId: datacenterId, name: name))
        self.condition.unlock()
    }

    private func currentSinks() -> [NetworkEngineUpdateSink] {
        self.condition.lock()
        defer {
            self.condition.unlock()
        }
        return self.sinks
    }

    private func currentDelegate() -> NetworkEngineSessionDelegate? {
        self.condition.lock()
        defer {
            self.condition.unlock()
        }
        return self.delegate
    }
}
