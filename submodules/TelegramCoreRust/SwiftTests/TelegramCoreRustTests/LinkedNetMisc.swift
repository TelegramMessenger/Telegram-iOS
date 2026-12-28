#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class LinkedMiscProtocol: URLProtocol {
    static let hosts = Atomic<[String]>(value: [])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        _ = LinkedMiscProtocol.hosts.modify { $0 + [request.url?.host ?? ""] }
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

private func linkedMiscJSON(_ value: JSON) -> Any {
    switch value {
    case .null: return NSNull()
    case let .number(number): return number
    case let .string(string): return string
    case let .bool(bool): return bool
    case let .array(array): return array.map(linkedMiscJSON)
    case let .dictionary(dictionary): return dictionary.mapValues(linkedMiscJSON)
    }
}

private func linkedMiscEvents(_ host: OfflineAccountCase, _ postbox: Postbox) throws -> [Any] {
    try host.first(postbox.transaction { transaction -> [Any] in
        var result: [Any] = []
        transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeAppLogEvents) { entry in
            if let operation = entry.contents as? SynchronizeAppLogEventsOperation, case let .add(_, type, peerId, data) = operation.content {
                result.append([type, peerId?.toInt64() ?? -1, linkedMiscJSON(data), operation.collectionId ?? "-"] as [Any])
            }
            return true
        }
        return result
    })
}

func observeLinkedNetMisc(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    URLProtocol.registerClass(LinkedMiscProtocol.self)
    defer { URLProtocol.unregisterClass(LinkedMiscProtocol.self) }
    var trace: [Any] = []
    try host.withAccount { account, _ in
        let stats = NetworkStatsContext(postbox: account.postbox)
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "stats":
                let events = (a[1] as! [[Any]]).flatMap { spec -> [NetworkStatsContext.DownloadEvent] in
                    Array(repeating: NetworkStatsContext.DownloadEvent(networkType: NetworkStatsContext.NetworkType(rawValue: Int32(spec[1] as! Int))!, datacenterId: Int32(spec[2] as! Int), size: spec[3] as! Double, networkDuration: spec[4] as! Double, issueDuration: spec[5] as! Double), count: spec[0] as! Int)
                }
                stats.add(downloadEvents: events)
            case "logged":
                let count = a[1] as! Int
                let deadline = Date().addingTimeInterval(30)
                var events = try linkedMiscEvents(host, account.postbox)
                while events.count < count {
                    guard Date() < deadline else { throw CocoaError(.userCancelled) }
                    Thread.sleep(forTimeInterval: 0.02)
                    events = try linkedMiscEvents(host, account.postbox)
                }
                if a[2] as! Double > 0 {
                    Thread.sleep(forTimeInterval: a[2] as! Double)
                    events = try linkedMiscEvents(host, account.postbox)
                }
                trace.append(events)
            case "http":
                let events = Atomic<[String]>(value: [])
                let subscription = fetchHttpResource(url: a[1] as! String, preserveExactUrl: a[2] as! Bool).start(next: { _ in
                    _ = events.modify { $0 + ["next"] }
                }, error: { _ in
                    _ = events.modify { $0 + ["error"] }
                }, completed: {
                    _ = events.modify { $0 + ["completed"] }
                })
                Thread.sleep(forTimeInterval: 0.3)
                subscription.dispose()
                trace.append([events.with { $0 }, LinkedMiscProtocol.hosts.with { $0 }] as [Any])
            case "managed":
                let completed = Atomic<Bool>(value: false)
                let subscription = managedNetworkTelemetryReports(postbox: account.postbox, network: account.network).start(completed: {
                    _ = completed.swap(true)
                })
                subscription.dispose()
                trace.append([account.network.telemetry != nil, completed.with { $0 }])
            case "recording":
                let enabled = a[1] as! Bool
                let variant = a[2] as! String
                _ = try host.first(account.postbox.transaction { transaction in
                    updateAppConfiguration(transaction: transaction, { configuration in
                        var configuration = configuration
                        configuration.data = .dictionary(["network_telemetry_enabled": .bool(enabled), "network_telemetry_variant": .string(variant)])
                        return configuration
                    })
                })
                let engine = ScriptedEngine()
                engine.enqueue("help.getNearestDc", [.error("LINKED_FIXTURE")])
                let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: SessionContractEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
                let keys = Atomic<[String: Data]>(value: [:])
                let keychain = Keychain(get: { key in keys.with { $0[key] } }, set: { key, data in
                    _ = keys.modify { var next = $0; next[key] = data; return next }
                }, remove: { key in
                    _ = keys.modify { var next = $0; next[key] = nil; return next }
                })
                let tempBase = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
                let directory = tempBase.appendingPathComponent("linked-misc-\(UUID().uuidString)").path
                try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(atPath: directory) }
                var appConfiguration = AppConfiguration.defaultValue
                appConfiguration.data = .dictionary(["network_telemetry_enabled": .bool(true)])
                let network = try host.first(initializedNetwork(accountId: AccountRecordId(rawValue: 5101), arguments: arguments, supplementary: false, datacenterId: 2, keychain: keychain, basePath: directory, testingEnvironment: true, languageCode: nil, proxySettings: nil, networkSettings: nil, phoneNumber: nil, useRequestTimeoutTimers: false, appConfiguration: appConfiguration, awaitsLaunchLead: false))
                let completed = Atomic<Bool>(value: false)
                let subscription = managedNetworkTelemetryReports(postbox: account.postbox, network: network).start(completed: {
                    _ = completed.swap(true)
                })
                defer { subscription.dispose() }
                _ = try host.first(account.postbox.transaction { _ in true })
                _ = try host.terminal(network.request(Api.functions.help.getNearestDc()))
                var variants: [Any] = []
                if let telemetry = network.telemetry {
                    let report = telemetry.makeReport(maxFailures: 10)
                    variants = report.summaries.filter { $0.requests > 0 }.map { $0.variant.map { $0 as Any } ?? NSNull() }
                }
                trace.append([network.telemetry != nil, completed.with { $0 }, variants] as [Any])
            default:
                preconditionFailure("unknown misc action")
            }
        }
    }
    return trace
}
#endif
