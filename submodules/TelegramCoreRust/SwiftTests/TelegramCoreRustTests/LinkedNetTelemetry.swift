#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramApi
@testable import TelegramCore

private final class LinkedTelemetryClock {
    var now = 0.0
    var wall = 0.0
}

private func linkedTelemetryJSON<T: Encodable>(_ value: T) throws -> Any {
    let encoder = JSONEncoder()
    encoder.keyEncodingStrategy = .convertToSnakeCase
    return try JSONSerialization.jsonObject(with: encoder.encode(value), options: [.fragmentsAllowed])
}

private func linkedTelemetryValue(_ value: Any) -> JSON {
    if let value = value as? String { return .string(value) }
    if let value = value as? [String: Any] { return .dictionary(value.mapValues(linkedTelemetryValue)) }
    if let value = value as? [Any] { return .array(value.map(linkedTelemetryValue)) }
    if let value = value as? NSNumber {
        if CFGetTypeID(value) == CFBooleanGetTypeID() { return .bool(value.boolValue) }
        return .number(value.doubleValue)
    }
    return .null
}

private func linkedTelemetryObject(_ value: JSON) -> Any {
    switch value {
    case .null: return NSNull()
    case let .bool(value): return ["bool", value] as [Any]
    case let .number(value): return value
    case let .string(value): return value
    case let .array(value): return value.map(linkedTelemetryObject)
    case let .dictionary(value): return value.mapValues(linkedTelemetryObject)
    }
}

private func linkedTelemetryReport(_ report: NetworkTelemetryReport) throws -> Any {
    return ["summaries": try report.summaries.map { try linkedTelemetryJSON($0) }, "failures": try report.failures.map { try linkedTelemetryJSON($0) }] as [String: Any]
}

private func linkedTelemetryEvents(_ events: [NetworkTelemetryEvent]) -> [[Any]] {
    return events.map { [$0.type, linkedTelemetryObject($0.data)] }
}

private func linkedTelemetryReporterLifecycle(telemetry: NetworkTelemetry, clock: LinkedTelemetryClock, configuration: NetworkTelemetryConfiguration, acknowledge: Bool, onStart: @escaping () -> Void) -> [String: Any] {
    var batches: [[[Any]]] = []
    var pendingAtStart: [[Int64]] = []
    var acknowledgeEnqueue: (() -> Void)?
    var disposals = 0
    let reporter = NetworkTelemetryReporter(telemetry: telemetry, wallClock: { clock.wall }, enqueue: { events in
        Signal { subscriber in
            batches.append(linkedTelemetryEvents(events))
            pendingAtStart.append(telemetry.pendingFailures.map(\.sequence))
            onStart()
            acknowledgeEnqueue = { subscriber.putCompletion() }
            return ActionDisposable { disposals += 1 }
        }
    })
    let signal = reporter.reportIfDue(configuration: configuration)
    let before = telemetry.pendingFailures.map(\.sequence)
    let periodBeforeStart = telemetry.periodStart
    let batchesBeforeStart = batches.count
    var completions = 0
    let subscription = signal.start(completed: { completions += 1 })
    let completionsAfterStart = completions
    let pendingAfterStart = telemetry.pendingFailures.map(\.sequence)
    if acknowledge { acknowledgeEnqueue?() }
    let completionsAfterAcknowledgment = completions
    subscription.dispose()
    if !acknowledge { acknowledgeEnqueue?() }
    return [
        "before": before, "period_before_start": periodBeforeStart, "batches_before_start": batchesBeforeStart,
        "batches": batches, "pending_at_start": pendingAtStart, "pending_after_start": pendingAfterStart,
        "period_after_start": telemetry.periodStart, "completions_after_start": completionsAfterStart,
        "completions_after_acknowledgment": completionsAfterAcknowledgment, "completions_after_dispose": completions,
        "disposals": disposals
    ]
}

private func linkedTelemetryLog(postbox: Postbox, host: OfflineAccountCase) throws -> [[Any]] {
    return try host.first(postbox.transaction { transaction -> [[Any]] in
        var rows: [[Any]] = []
        transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeAppLogEvents) { entry in
            if let operation = entry.contents as? SynchronizeAppLogEventsOperation, case let .add(time, type, peerId, data) = operation.content {
                rows.append([type, linkedTelemetryObject(data), time, peerId?.toInt64() as Any, operation.collectionId as Any])
            }
            return true
        }
        return rows
    })
}

private func linkedTelemetryEnqueue(_ input: [[[Any]]], postbox: Postbox, host: OfflineAccountCase) throws -> [[[Any]]] {
    return try input.map { batch in
        let events = batch.map { NetworkTelemetryEvent(type: $0[0] as! String, data: linkedTelemetryValue($0[1])) }
        let disposable = _internal_enqueueNetworkTelemetryEvents(postbox: postbox, events: events).start()
        disposable.dispose()
        return try linkedTelemetryLog(postbox: postbox, host: host)
    }
}

private func linkedTelemetryManagedPreferences(startup: [String: Any], preferences: [[String: Any]], directory: URL, account: Account, host: OfflineAccountCase) throws -> [String: Any] {
    let keys = Atomic<[String: Data]>(value: [:])
    let keychain = Keychain(get: { key in keys.with { $0[key] } }, set: { key, data in
        _ = keys.modify { values in
            var values = values
            values[key] = data
            return values
        }
    }, remove: { key in
        _ = keys.modify { values in
            var values = values
            values.removeValue(forKey: key)
            return values
        }
    })
    let network = try host.first(initializedNetwork(accountId: account.id, arguments: account.networkArguments, supplementary: false, datacenterId: 2, keychain: keychain, basePath: directory.path, testingEnvironment: true, languageCode: nil, proxySettings: nil, networkSettings: nil, phoneNumber: nil, useRequestTimeoutTimers: false, appConfiguration: AppConfiguration(data: linkedTelemetryValue(startup), hash: 0), awaitsLaunchLead: false))
    func setPreferences(_ values: [String: Any]) throws {
        let configuration = AppConfiguration(data: linkedTelemetryValue(values), hash: 0)
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            updateAppConfiguration(transaction: transaction, { _ in configuration })
            return true
        })
    }
    func variant() -> Any { return network.telemetry?.makeReport(maxFailures: 0).summaries.last?.variant as Any }
    let startupVariant = variant()
    try setPreferences(preferences[0])
    let subscription = managedNetworkTelemetryReports(postbox: account.postbox, network: network).start()
    defer {
        subscription.dispose()
        network.telemetry?.waitForStore()
    }
    var variants: [Any] = []
    for (index, values) in preferences.enumerated() {
        if index != 0 { try setPreferences(values) }
        variants.append(try host.first(account.postbox.transaction { _ in variant() }))
    }
    return ["has_recorder": network.telemetry != nil, "startup_variant": startupVariant, "variants": variants, "events": try linkedTelemetryLog(postbox: account.postbox, host: host)]
}

private func linkedTelemetryRequest(_ method: String, payload: Int, expected: Int32, retry: @escaping () -> Bool) -> NetworkEngineRequest {
    let description = FunctionDescription(name: method, parameters: [])
    return NetworkEngineRequest(
        payload: Data(count: payload),
        metadata: WrappedRequestMetadata(metadata: method, tag: nil),
        shortMetadata: method.isEmpty ? WrappedRequestShortMetadata(shortMetadata: "opaque") : WrappedRequestShortMetadata(shortMetadata: WrappedShortFunctionDescription(description)),
        parse: { $0 },
        options: NetworkEngineRequestOptions(expectedResponseSize: expected),
        shouldContinueAfterError: { _ in retry() },
        dependsOn: nil,
        acknowledged: nil,
        progress: nil,
        completed: { _ in })
}

private func linkedTelemetryEngineRole(_ value: String) -> NetworkTelemetryRole {
    let role: NetworkEngineSessionRole
    switch value {
    case "main": role = .main
    case "worker": role = .worker(masterDatacenterId: 2, isMedia: false, isCdn: false)
    case "media": role = .worker(masterDatacenterId: 2, isMedia: true, isCdn: false)
    default: role = .worker(masterDatacenterId: 2, isMedia: true, isCdn: true)
    }
    return NetworkTelemetryRole(role)
}

private func linkedTelemetryResponse(_ networkType: Int32) -> NetworkEngineResponseInfo {
    return NetworkEngineResponseInfo(timestamp: 7200, networkType: networkType, duration: 0)
}

private func linkedTelemetryTempBase() -> URL {
    var candidates: [URL] = []
    if let env = ProcessInfo.processInfo.environment["TMPDIR"], !env.isEmpty {
        candidates.append(URL(fileURLWithPath: env, isDirectory: true))
    }
    candidates.append(URL(fileURLWithPath: "/tmp", isDirectory: true))
    candidates.append(FileManager.default.temporaryDirectory)
    for base in candidates {
        let probe = base.appendingPathComponent("net-telemetry-probe-\(UUID().uuidString)")
        if (try? Data([0]).write(to: probe, options: .atomic)) != nil {
            try? FileManager.default.removeItem(at: probe)
            return base
        }
    }
    return candidates[0]
}

func observeLinkedNetTelemetry(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    let directory = linkedTelemetryTempBase().appendingPathComponent("net-telemetry-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = directory.appendingPathComponent("store")
    for (name, text) in (input["files"] as? [String: String]) ?? [:] {
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: store.appendingPathComponent(name))
    }
    let clock = LinkedTelemetryClock()
    var retries = true
    var trace: [Any] = []
    var telemetry: NetworkTelemetry!
    var requests: [String: NetworkEngineRequest] = [:]
    var report = NetworkTelemetryReport(summaries: [], failures: [])

    func open(_ options: [String: Any]) throws {
        let path: String?
        switch options["directory"] as? String ?? "store" {
        case "none": path = nil
        case "blocked":
            let file = directory.appendingPathComponent("blocked")
            try Data().write(to: file)
            path = file.appendingPathComponent("child").path
        default: path = store.path
        }
        telemetry = NetworkTelemetry(directory: path, layer: options["layer"] as? Int32 ?? 214, app: options["app"] as? String ?? "1.0", system: options["system"] as? String ?? "macos-1.0.0", variant: options["variant"] as? String, stalledAfter: (options["stalledAfter"] as? Double) ?? 60, watchEvery: (options["watchEvery"] as? Int) ?? 1, clock: { clock.now }, wallClock: { clock.wall })
    }

    for a in input["actions"] as! [[Any]] {
        switch a[0] as! String {
        case "open": try open(a[1] as! [String: Any])
        case "close":
            telemetry.waitForStore()
            telemetry = nil
        case "clock": clock.now = a[1] as! Double
        case "wall": clock.wall = a[1] as! Double
        case "begin":
            let request = linkedTelemetryRequest(a[2] as! String, payload: a[5] as! Int, expected: a[6] as! Int32, retry: { retries })
            requests[a[1] as! String] = request
            telemetry.begin(request: request, engine: .rust, role: linkedTelemetryEngineRole(a[3] as! String), datacenterId: a[4] as! Int)
        case "complete":
            requests[a[1] as! String]!.completed(.success(.init(result: true, info: linkedTelemetryResponse(a[2] as! Int32))))
        case "fail":
            requests[a[1] as! String]!.completed(.failure(.init(error: MTRpcError(errorCode: a[2] as! Int32, errorDescription: a[3] as? String), info: linkedTelemetryResponse(a[4] as! Int32))))
        case "error":
            retries = a[5] as! Bool
            trace.append(requests[a[1] as! String]!.shouldContinueAfterError(.init(floodWaitSeconds: a[2] as! Int, floodWaitErrorText: a[3] as? String, internalServerErrorCount: a[4] as! Int)))
        case "drop":
            let request = requests[a[1] as! String]!
            telemetry.dropped(request: request, info: request.telemetryInfo!)
        case "release": requests.removeValue(forKey: a[1] as! String)
        case "bulk":
            for index in 0 ..< (a[1] as! Int) {
                let request = linkedTelemetryRequest((a[2] as! String) + ((a[3] as! Bool) ? String(index) : ""), payload: 4, expected: 0, retry: { true })
                telemetry.begin(request: request, engine: .rust, role: .worker, datacenterId: 2)
                switch a[4] as! String {
                case "complete": request.completed(.success(.init(result: true, info: linkedTelemetryResponse(0))))
                case "fail": request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "BULK"), info: linkedTelemetryResponse(0))))
                default: requests["\(a[2])\(index)"] = request
                }
            }
        case "releaseAll": requests.removeAll()
        case "check": telemetry.checkStalledRequests()
        case "watched": trace.append(telemetry.watchedRequestCount)
        case "connection":
            let s = a[1] as! [Any]
            telemetry.connectionStateChanged(.init(isNetworkAvailable: s[0] as! Bool, isConnected: s[1] as! Bool, isUpdatingConnectionContext: s[2] as! Bool, isPerformingServiceTasks: s[3] as! Bool, proxyAddress: s[4] as? String, proxyHasConnectionIssues: s[5] as! Bool))
        case "online": telemetry.setUserOnline(a[1] as! Bool)
        case "suspended": telemetry.setSuspended(a[1] as! Bool)
        case "reset": telemetry.sessionReset()
        case "connDrop":
            telemetry.connectionDropped(role: linkedTelemetryEngineRole(a[1] as! String), .init(reason: a[2] as! String, answered: a[3] as! Bool, age: a[4] as! Double))
        case "variant": telemetry.setVariant(a[1] as? String)
        case "write": telemetry.writeSummary()
        case "sleep": Thread.sleep(forTimeInterval: a[1] as! Double)
        case "report":
            trace.append(try linkedTelemetryReport(telemetry.makeReport(maxFailures: a[1] as! Int)))
        case "take":
            report = telemetry.takeReport(maxFailures: a[1] as! Int)
            trace.append(try linkedTelemetryReport(report))
        case "commit": telemetry.commit(report: report)
        case "state":
            trace.append([telemetry.periodStart, telemetry.endedPeriodCount, telemetry.pendingFailureCount] as [Any])
        case "failures":
            trace.append(try telemetry.pendingFailures.map { record -> Any in
                let value = try linkedTelemetryJSON(record) as! [String: Any]
                return (a.count > 1 ? (a[1] as! [String]) : Array(value.keys)).reduce(into: [String: Any]()) { $0[$1] = value[$1] ?? NSNull() }
            })
        case "counts":
            let summary = telemetry.makeReport(maxFailures: 0).summaries.last!
            trace.append([summary.requests, summary.methods.count, summary.droppedFailures, summary.methods.filter { $0.method == "other" }.map { "\($0.engine) \($0.role.rawValue) \($0.count) \($0.failures.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))" }] as [Any])
        case "sequences":
            let records = telemetry.pendingFailures
            trace.append([records.count, records.first?.sequence ?? 0, records.last?.sequence ?? 0] as [Any])
        case "files":
            telemetry.waitForStore()
            var files: [String: Any] = [:]
            for name in a[1] as! [String] {
                files[name] = (try? String(contentsOf: store.appendingPathComponent(name), encoding: .utf8)) ?? NSNull()
            }
            trace.append(files)
        case "awaitFailures":
            let deadline = Date().addingTimeInterval(30)
            while telemetry.pendingFailureCount < a[1] as! Int {
                guard Date() < deadline else { throw CocoaError(.userCancelled) }
                Thread.sleep(forTimeInterval: 0.02)
            }
        case "awaitFile":
            let deadline = Date().addingTimeInterval(30)
            while (try? String(contentsOf: store.appendingPathComponent(a[1] as! String), encoding: .utf8))?.contains(a[2] as! String) != true {
                guard Date() < deadline else { throw CocoaError(.userCancelled) }
                Thread.sleep(forTimeInterval: 0.02)
            }
        case "permissions":
            telemetry.waitForStore()
            try FileManager.default.setAttributes([.posixPermissions: a[2] as! Int], ofItemAtPath: store.appendingPathComponent(a[1] as! String).path)
        case "fullDisk":
            telemetry.waitForStore()
            let size = try FileManager.default.attributesOfItem(atPath: store.appendingPathComponent("failures.jsonl").path)[.size] as! Int
            var saved = rlimit()
            getrlimit(RLIMIT_FSIZE, &saved)
            var limited = saved
            limited.rlim_cur = rlim_t(size + (a[2] as! Int))
            let handler = signal(SIGXFSZ, SIG_IGN)
            setrlimit(RLIMIT_FSIZE, &limited)
            requests[a[1] as! String]!.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "FULL"), info: linkedTelemetryResponse(0))))
            telemetry.waitForStore()
            setrlimit(RLIMIT_FSIZE, &saved)
            signal(SIGXFSZ, handler)
        case "lines":
            telemetry.waitForStore()
            let text = (try? String(contentsOf: store.appendingPathComponent("failures.jsonl"), encoding: .utf8)) ?? ""
            trace.append(text.split(separator: "\n").count)
        case "shared":
            let path = directory.appendingPathComponent("shared").path
            let other = directory.appendingPathComponent("other").path
            var first: NetworkTelemetry? = NetworkTelemetry.shared(directory: path, layer: 1, app: "a", system: "s", variant: nil)
            let second = NetworkTelemetry.shared(directory: path, layer: 2, app: "b", system: "t", variant: "v")
            let third = NetworkTelemetry.shared(directory: other, layer: 1, app: "a", system: "s", variant: nil)
            trace.append([first === second, first === third])
            first = nil
        case "configuration":
            trace.append((a[1] as! [Any]).map { value -> Any in
                let data = (value as? [String: Any]).map { linkedTelemetryValue($0) }
                let c = NetworkTelemetryConfiguration.with(appConfiguration: AppConfiguration(data: data, hash: 0))
                return [c.isEnabled, c.variant as Any, c.reportInterval] as [Any]
            })
        case "shouldRecord":
            networkTelemetryOverrides.recording = true
            let forced = networkTelemetryShouldRecord(supplementary: false, isAppExtension: false, configuration: .init(isEnabled: true, variant: nil, reportInterval: 1))
            networkTelemetryOverrides.recording = nil
            trace.append([forced, networkTelemetryShouldRecord(supplementary: false, isAppExtension: false, configuration: .init(isEnabled: true, variant: nil, reportInterval: 1))])
        case "recordingPolicy":
            let saved = networkTelemetryOverrides.recording
            defer { networkTelemetryOverrides.recording = saved }
            trace.append((a[1] as! [[Any]]).map { row in
                networkTelemetryOverrides.recording = row[0] as? Bool
                return networkTelemetryShouldRecord(supplementary: row[1] as! Bool, isAppExtension: row[2] as! Bool, configuration: .init(isEnabled: row[3] as! Bool, variant: nil, reportInterval: 3600))
            })
        case "system":
            let version = ProcessInfo.processInfo.operatingSystemVersion
            trace.append([networkTelemetrySystemVersion(), "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"])
        case "due":
            trace.append((a[1] as! [[Any]]).map { v in
                networkTelemetryReportIsDue(now: v[0] as! Double, periodStart: v[1] as! Double, pendingFailures: v[2] as! Int, endedPeriods: v[3] as! Int, configuration: .init(isEnabled: v[4] as! Bool, variant: nil, reportInterval: v[5] as! Double))
            })
        case "events":
            let events = networkTelemetryEvents(report: report, reportId: a[1] as! Int64, failuresPerEvent: a[2] as! Int)
            trace.append(linkedTelemetryEvents(events))
        case "reporter":
            var queued: [[NetworkTelemetryEvent]] = []
            let completes = a[3] as! Bool
            let reporter = NetworkTelemetryReporter(telemetry: telemetry, wallClock: { clock.wall }, enqueue: { events in
                queued.append(events)
                return completes ? .complete() : .never()
            })
            var completed = false
            let disposable = reporter.reportIfDue(configuration: .init(isEnabled: a[1] as! Bool, variant: a[2] as? String, reportInterval: 3600)).start(completed: { completed = true })
            disposable.dispose()
            let ids = Set(queued.flatMap { $0 }.compactMap { event -> String? in
                if case let .dictionary(data) = event.data, case let .string(id)? = data["report_id"] { return id }
                return nil
            })
            trace.append([completed, queued.map { $0.map(\.type) }, ids.count, telemetry.pendingFailureCount] as [Any])
        case "reporterLifecycle":
            let config = a[1] as! [Any]
            let configuration = NetworkTelemetryConfiguration(isEnabled: config[0] as! Bool, variant: config[1] as? String, reportInterval: config[2] as! Double)
            trace.append(linkedTelemetryReporterLifecycle(telemetry: telemetry, clock: clock, configuration: configuration, acknowledge: a[2] as! Bool, onStart: {
                if let event = a[3] as? [Any] {
                    requests[event[0] as! String]!.completed(.failure(.init(error: MTRpcError(errorCode: event[1] as! Int32, errorDescription: event[2] as? String), info: linkedTelemetryResponse(event[3] as! Int32))))
                }
            }))
        case "enqueue":
            try host.withAccount { account, _ in
                trace.append(try linkedTelemetryEnqueue(a[1] as! [[[Any]]], postbox: account.postbox, host: host))
            }
        case "managedPreferences":
            try host.withAccount { account, _ in
                trace.append(try linkedTelemetryManagedPreferences(startup: a[1] as! [String: Any], preferences: a[2] as! [[String: Any]], directory: directory, account: account, host: host))
            }
        case "managed":
            try host.withAccount { account, _ in
                trace.append(try host.terminal(managedNetworkTelemetryReports(postbox: account.postbox, network: account.network)))
                trace.append(try host.terminal(_internal_enqueueNetworkTelemetryEvents(postbox: account.postbox, events: [.init(type: "t", data: .dictionary([:]))])))
            }
        case "encode":
            struct Probe: Encodable {
                let someFlag = true
                let count = 3
                let ratio = 0.5
                let missing: String? = nil
                let nested: [[String: String?]] = [["a": nil, "b": "c"]]
                func encode(to encoder: Encoder) throws {
                    enum Key: String, CodingKey { case someFlag, count, ratio, missing, nested }
                    var c = encoder.container(keyedBy: Key.self)
                    try c.encode(someFlag, forKey: .someFlag)
                    try c.encode(count, forKey: .count)
                    try c.encode(ratio, forKey: .ratio)
                    try c.encodeNil(forKey: .missing)
                    try c.encode(nested, forKey: .nested)
                }
            }
            trace.append(linkedTelemetryObject(networkTelemetryJSON(Probe())!))
            trace.append(networkTelemetryJSON(3.0) == nil)
            trace.append(networkTelemetryJSON(Double.infinity) == nil)
        default: throw CocoaError(.featureUnsupported)
        }
    }
    return trace
}
#endif
