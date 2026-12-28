#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import SwiftSignalKit
@testable import TelegramCore

private final class LinkedEngineEvents {
    var values: [Any] = []

    func add(_ value: [Any]) {
        values.append(value)
    }

    func take() -> [Any] {
        let result = values
        values = []
        return result
    }
}

private final class LinkedEngineState {
    let events = LinkedEngineEvents()
    var delegate: NetworkEngineSessionDelegate?
    var sinks: [NetworkEngineUpdateSink] = []
    var dropObserver: ((NetworkEngineConnectionDrop) -> Void)?
    var requests: [NetworkEngineRequest] = []
    var refuses = false
    var clock = 0.0
}

private class LinkedEngineSessionBase {
    let datacenterId: Int
    let state: LinkedEngineState
    init(datacenterId: Int, state: LinkedEngineState) {
        self.datacenterId = datacenterId
        self.state = state
    }

    func setPaused(_ paused: Bool) { state.events.add(["paused", paused]) }
    func setOnline(_ online: Bool) { state.events.add(["online", online]) }
    func awaitLaunchLead() { state.events.add(["awaitLead"]) }
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {
        state.sinks.append(sink)
        state.events.add(["sink"])
    }
    func stop() { state.events.add(["stop"]) }

    func add(_ request: NetworkEngineRequest) -> Disposable {
        let index = state.requests.count
        state.requests.append(request)
        state.events.add(["added", index, Array(request.payload).map { Int($0) }])
        if state.refuses {
            return EmptyDisposable
        }
        return ActionDisposable { [events = state.events] in
            events.add(["cancelled", index])
        }
    }
}

private final class LinkedEngineSession: LinkedEngineSessionBase, NetworkEngineSession, NetworkEngineRequestService {
    var requestService: NetworkEngineRequestService { self }
}

private final class LinkedEngineDroppingSession: LinkedEngineSessionBase, NetworkEngineSession, NetworkEngineRequestService {
    var requestService: NetworkEngineRequestService { self }

    func observeConnectionDrops(_ observer: @escaping (NetworkEngineConnectionDrop) -> Void) {
        state.dropObserver = observer
        state.events.add(["observed"])
    }
}

private final class LinkedEngine: NetworkEngine {
    let kind: NetworkEngineKind = .rust
    let state: LinkedEngineState
    var reportsDrops = true

    init(state: LinkedEngineState) {
        self.state = state
    }

    func activate() { state.events.add(["activated"]) }
    func deactivate() { state.events.add(["deactivated"]) }

    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession {
        let roleValue: Any
        switch role {
        case .main:
            roleValue = "main"
        case let .worker(masterDatacenterId, isMedia, isCdn):
            roleValue = [masterDatacenterId, isMedia, isCdn] as [Any]
        }
        state.events.add(["session", datacenterId, roleValue, delegate != nil])
        if let delegate = delegate {
            state.delegate = delegate
        }
        if reportsDrops {
            return LinkedEngineDroppingSession(datacenterId: datacenterId, state: state)
        }
        return LinkedEngineSession(datacenterId: datacenterId, state: state)
    }
}

private final class LinkedEngineDelegate: NetworkEngineSessionDelegate {
    let events: LinkedEngineEvents

    init(events: LinkedEngineEvents) {
        self.events = events
    }

    func networkSessionAuthorizationRequired() { events.add(["authorizationRequired"]) }
    func networkSessionSoftAuthReset() { events.add(["softReset"]) }
    func networkSessionConnectionStateChanged(_ state: NetworkEngineConnectionState) {
        events.add(["connection", state.isConnected])
    }
}

private final class LinkedEngineSink: NetworkEngineUpdateSink {
    let events: LinkedEngineEvents

    init(events: LinkedEngineEvents) {
        self.events = events
    }

    func networkSessionDidReset(valid: NetworkSessionResetValidRequests) {
        events.add(["reset", valid.ids.map { $0.value }.sorted()])
    }

    func networkSessionDidReceive(message: Any) {
        events.add(["received", message as! String])
    }
}

private func linkedEngineJSON<T: Encodable>(_ value: T) throws -> Any {
    let encoder = JSONEncoder()
    encoder.keyEncodingStrategy = .convertToSnakeCase
    return try JSONSerialization.jsonObject(with: encoder.encode(value), options: [.fragmentsAllowed])
}

func observeLinkedNetEngine(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    let state = LinkedEngineState()
    let events = state.events
    let inner = LinkedEngine(state: state)
    let telemetry = NetworkTelemetry(directory: nil, layer: 214, app: "1.0", system: "test-1", variant: nil, stalledAfter: 60, watchEvery: 1, clock: { state.clock }, wallClock: { 7210.0 })
    let recording = RecordingNetworkEngine(engine: inner, telemetry: telemetry)
    var delegate: LinkedEngineDelegate? = LinkedEngineDelegate(events: events)
    var sessions: [String: NetworkEngineSession] = [:]
    var requests: [String: NetworkEngineRequest] = [:]
    var disposables: [String: Disposable] = [:]

    let timeline = LaunchSyncTimeline(label: "count")
    let counting = LaunchRequestCountingNetworkEngine(engine: inner, timeline: timeline)

    var trace: [Any] = []
    for a in input["actions"] as! [[Any]] {
        switch a[0] as! String {
        case "take":
            trace.append(events.take())
        case "kind":
            events.add(["kind", recording.kind == .rust])
            recording.activate()
            recording.deactivate()
        case "reportsDrops":
            inner.reportsDrops = a[1] as! Bool
        case "session":
            let spec = a[2] as! [String: Any]
            let role: NetworkEngineSessionRole = (spec["worker"] as? Bool ?? false) ? .worker(masterDatacenterId: 2, isMedia: spec["media"] as? Bool ?? false, isCdn: false) : .main
            let session = recording.makeSession(datacenterId: spec["dc"] as! Int, role: role, usageCalculationInfo: nil, delegate: (spec["delegate"] as? Bool ?? false) ? delegate : nil)
            sessions[a[1] as! String] = session
            events.add(["made", session.datacenterId])
        case "countingKind":
            events.add(["kind", counting.kind == .rust])
            counting.activate()
            counting.deactivate()
        case "countingSession":
            let session = counting.makeSession(datacenterId: a[2] as! Int, role: .main, usageCalculationInfo: nil, delegate: delegate)
            sessions[a[1] as! String] = session
            events.add(["made", session.datacenterId])
        case "startCounting":
            timeline.startCountingRequests()
        case "summary":
            events.add(["summary", timeline.record.summaryLine()])
        case "releaseDelegate":
            delegate = nil
        case "pause":
            sessions[a[1] as! String]!.setPaused(a[2] as! Bool)
        case "online":
            sessions[a[1] as! String]!.setOnline(a[2] as! Bool)
        case "lead":
            sessions[a[1] as! String]!.awaitLaunchLead()
        case "sink":
            sessions[a[1] as! String]!.addUpdateSink(LinkedEngineSink(events: events))
        case "stop":
            sessions[a[1] as! String]!.stop()
        case "observe":
            sessions[a[1] as! String]!.observeConnectionDrops { drop in
                events.add(["drop", drop.reason, drop.answered, drop.age])
            }
        case "engineDrop":
            if let observer = state.dropObserver {
                observer(NetworkEngineConnectionDrop(reason: a[1] as! String, answered: a[2] as! Bool, age: a[3] as! Double))
            } else {
                events.add(["noObserver"])
            }
        case "engineAuthorizationRequired":
            state.delegate!.networkSessionAuthorizationRequired()
        case "engineSoftReset":
            state.delegate!.networkSessionSoftAuthReset()
        case "engineConnection":
            let connected = a[1] as! Bool
            state.delegate!.networkSessionConnectionStateChanged(NetworkEngineConnectionState(isNetworkAvailable: true, isConnected: connected, isUpdatingConnectionContext: false, isPerformingServiceTasks: false, proxyAddress: nil, proxyHasConnectionIssues: false))
        case "engineReset":
            let valid = a[1] as! [Int]
            let value = valid.isEmpty ? NetworkSessionResetValidRequests.none : NetworkSessionResetValidRequests(ids: Set(valid.map { NetworkRequestId(value: Int64($0)) }))
            for sink in state.sinks {
                sink.networkSessionDidReset(valid: value)
            }
            events.add(["contains", value.contains(NetworkRequestId(value: 7))])
        case "engineMessage":
            for sink in state.sinks {
                sink.networkSessionDidReceive(message: a[1] as! String)
            }
        case "requestId":
            events.add(["requestId", "\(NetworkRequestId(value: Int64(a[1] as! Int)))"])
        case "request":
            requests[a[1] as! String] = NetworkEngineRequest(payload: Data((a[3] as! [Int]).map { UInt8($0) }), name: a[2] as! String, parse: { data in
                events.add(["parsed", data.count])
                return data.count
            }, shouldContinueAfterError: { context in
                events.add(["policy", context.floodWaitSeconds])
                return true
            }, completed: { result in
                switch result {
                case let .success(response):
                    events.add(["completed", response.result as! Int])
                case let .failure(failure):
                    events.add(["failed", failure.error.errorDescription ?? ""])
                }
            })
        case "describe":
            let request = requests[a[1] as! String]!
            events.add(["describe", request.metadata.description, request.shortMetadata.description, request.shortMetadata.functionName.map { $0 as Any } ?? NSNull(), request.metadata.tag != nil, Int(request.options.expectedResponseSize), request.options.isLaunchLead, request.options.needsTimeoutTimer, request.dependsOn != nil, request.acknowledged != nil, request.progress != nil])
        case "add":
            state.refuses = a[3] as! Bool
            disposables[a[2] as! String] = sessions[a[1] as! String]!.requestService.add(requests[a[2] as! String]!)
        case "cancel":
            disposables.removeValue(forKey: a[1] as! String)!.dispose()
        case "continue":
            events.add(["continue", requests[a[1] as! String]!.shouldContinueAfterError(NetworkEngineErrorContext(floodWaitSeconds: a[2] as! Int, floodWaitErrorText: "FLOOD_WAIT_\(a[2] as! Int)", internalServerErrorCount: 0))])
        case "complete":
            let request = requests[a[1] as! String]!
            let result = request.parse(Data(count: a[2] as! Int))!
            request.completed(.success(NetworkEngineResponse(result: result, info: NetworkEngineResponseInfo(timestamp: 7210, networkType: 0, duration: 0))))
        case "release":
            requests.removeValue(forKey: a[1] as! String)
            state.requests.removeAll()
        case "clock":
            state.clock = a[1] as! Double
        case "watched":
            events.add(["watched", telemetry.watchedRequestCount])
        case "report":
            let report = telemetry.makeReport(maxFailures: 10)
            events.add(["summaries", try report.summaries.map { try linkedEngineJSON($0) }])
            events.add(["failures", try report.failures.map { try linkedEngineJSON($0) }])
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    telemetry.waitForStore()
    return trace
}
#endif
