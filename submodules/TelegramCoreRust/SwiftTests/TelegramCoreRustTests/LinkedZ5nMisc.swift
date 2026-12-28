#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore
#if os(iOS)
import CoreTelephony
#endif

func observeLinkedZ5nMisc(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    let tempBase = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    switch input["kind"] as! String {
    case "unencodableFailure":
        let dir = tempBase.appendingPathComponent("z5n-unencodable-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var now = 0.0
        let telemetry = NetworkTelemetry(directory: dir.path, layer: 214, app: "1.0", system: "macos-1.0.0", variant: nil, stalledAfter: 60, watchEvery: 1, clock: { now }, wallClock: { 7200.0 })
        let desc = Api.functions.help.getConfig().0
        let request = NetworkEngineRequest(
            payload: Data([1, 2, 3, 4]),
            metadata: WrappedRequestMetadata(metadata: "help.getConfig", tag: nil),
            shortMetadata: WrappedRequestShortMetadata(shortMetadata: WrappedShortFunctionDescription(desc)),
            parse: { $0 },
            options: NetworkEngineRequestOptions(expectedResponseSize: 0),
            shouldContinueAfterError: { _ in false },
            dependsOn: nil,
            acknowledged: nil,
            progress: nil,
            completed: { _ in }
        )
        now = -1e306
        telemetry.begin(request: request, engine: .rust, role: .main, datacenterId: 2)
        now = 0.0
        request.completed(.failure(.init(error: MTRpcError(errorCode: 500, errorDescription: "HUGE_DURATION"), info: NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0))))
        telemetry.waitForStore()
        let path = dir.appendingPathComponent("failures.jsonl").path
        let exists = FileManager.default.fileExists(atPath: path)
        return [telemetry.pendingFailureCount, exists] as [Any]
    case "managedDisabled":
        var result: [Any] = []
        try host.withAccount { account, _ in
            _ = try host.first(account.postbox.transaction { tx in
                updateAppConfiguration(transaction: tx, { config in
                    var config = config
                    config.data = .dictionary(["network_telemetry_enabled": .bool(false), "network_telemetry_variant": .string("off")])
                    return config
                })
            })
            let engine = ScriptedEngine()
            let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: SessionContractEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
            let keys = Atomic<[String: Data]>(value: [:])
            let keychain = Keychain(get: { k in keys.with { $0[k] } }, set: { k, d in
                _ = keys.modify { var next = $0; next[k] = d; return next }
            }, remove: { k in
                _ = keys.modify { var next = $0; next[k] = nil; return next }
            })
            let dir = tempBase.appendingPathComponent("z5n-managed-\(UUID().uuidString)").path
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: dir) }
            var initial = AppConfiguration.defaultValue
            initial.data = .dictionary(["network_telemetry_enabled": .bool(true)])
            let network = try host.first(initializedNetwork(accountId: AccountRecordId(rawValue: 5199), arguments: arguments, supplementary: false, datacenterId: 2, keychain: keychain, basePath: dir, testingEnvironment: true, languageCode: nil, proxySettings: nil, networkSettings: nil, phoneNumber: nil, useRequestTimeoutTimers: false, appConfiguration: initial, awaitsLaunchLead: false))
            let completed = Atomic<Bool>(value: false)
            let sub = managedNetworkTelemetryReports(postbox: account.postbox, network: network).start(completed: {
                _ = completed.swap(true)
            })
            _ = try host.first(account.postbox.transaction { _ in true })
            Thread.sleep(forTimeInterval: 0.05)
            sub.dispose()
            let recorded = network.telemetry != nil
            let stale = dir + "/off/network-telemetry"
            try FileManager.default.createDirectory(atPath: stale, withIntermediateDirectories: true)
            networkTelemetryOverrides.recording = false
            defer { networkTelemetryOverrides.recording = nil }
            let silent = try host.first(initializedNetwork(accountId: AccountRecordId(rawValue: 5200), arguments: arguments, supplementary: false, datacenterId: 2, keychain: keychain, basePath: dir + "/off", testingEnvironment: true, languageCode: nil, proxySettings: nil, networkSettings: nil, phoneNumber: nil, useRequestTimeoutTimers: false, appConfiguration: initial, awaitsLaunchLead: false))
            let deadline = Date().addingTimeInterval(20.0)
            while FileManager.default.fileExists(atPath: stale), Date() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            result = [recorded, completed.with { $0 }, silent.telemetry != nil, FileManager.default.fileExists(atPath: stale)]
        }
        return result
    case "networkType":
        #if os(iOS)
        let types: [String] = [
            CTRadioAccessTechnologyGPRS,
            CTRadioAccessTechnologyEdge,
            CTRadioAccessTechnologyCDMA1x,
            CTRadioAccessTechnologyLTE,
            CTRadioAccessTechnologyWCDMA,
            ""
        ].map { tech in
            switch CellularNetworkType(accessTechnology: tech) {
            case .unknown: return "unknown"
            case .gprs: return "gprs"
            case .edge: return "edge"
            case .thirdG: return "thirdG"
            case .lte: return "lte"
            }
        }
        let sub = currentNetworkType().start(next: { _ in })
        NotificationCenter.default.post(name: NSNotification.Name.CTServiceRadioAccessTechnologyDidChange, object: nil)
        Thread.sleep(forTimeInterval: 0.05)
        sub.dispose()
        return types
        #else
        return [
            String(describing: NetworkType(internalType: .none)),
            String(describing: NetworkType(internalType: .wifi)),
            String(describing: NetworkType(internalType: .cellular))
        ]
        #endif
    case "deallocatedNetworkWorker":
        let dir = tempBase.appendingPathComponent("z5n-dealloc-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let engine = ScriptedEngine()
        var manager: MultiplexedRequestManager!
        weak var weakNetwork: Network?
        autoreleasepool {
            let network = Network.makeForTesting(engine: engine, basePath: dir, encryptionProvider: SessionContractEncryptionProvider())
            weakNetwork = network
            manager = network.multiplexedRequestManager
        }
        let released = Date().addingTimeInterval(20)
        while weakNetwork != nil && Date() < released { Thread.sleep(forTimeInterval: 0.01) }
        let events = Atomic<Int>(value: 0)
        let sub = manager.request(to: .main(2), consumerId: 1, resourceId: nil, data: Api.functions.help.getNearestDc(), tag: nil, continueInBackground: false, expectedResponseSize: nil).start(next: { _ in
            _ = events.modify { $0 + 1 }
        }, error: { _ in
            _ = events.modify { $0 + 1 }
        }, completed: {
            _ = events.modify { $0 + 1 }
        })
        Thread.sleep(forTimeInterval: 0.5)
        sub.dispose()
        return [weakNetwork == nil, engine.payloads("help.getNearestDc").count, events.with { $0 }] as [Any]
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
