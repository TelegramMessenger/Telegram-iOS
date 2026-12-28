#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func z3eTelemetryNetwork(accountId: Int64, basePath: String, appConfiguration: AppConfiguration, host: OfflineAccountCase) throws -> Network {
    let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: SessionContractEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: ScriptedEngine())
    let keys = Atomic<[String: Data]>(value: [:])
    let keychain = Keychain(get: { key in keys.with { $0[key] } }, set: { key, data in
        _ = keys.modify { var next = $0; next[key] = data; return next }
    }, remove: { key in
        _ = keys.modify { var next = $0; next[key] = nil; return next }
    })
    return try host.first(initializedNetwork(accountId: AccountRecordId(rawValue: accountId), arguments: arguments, supplementary: false, datacenterId: 2, keychain: keychain, basePath: basePath, testingEnvironment: true, languageCode: nil, proxySettings: nil, networkSettings: nil, phoneNumber: nil, useRequestTimeoutTimers: false, appConfiguration: appConfiguration, awaitsLaunchLead: false))
}

private func z3eTelemetryState(_ telemetry: NetworkTelemetry) -> [String: Any] {
    return [
        "periodAtLeastTwoHoursOld": Date().timeIntervalSince1970 - telemetry.periodStart >= 7200.0,
        "endedPeriods": telemetry.endedPeriodCount,
        "sessionResets": telemetry.makeReport(maxFailures: 0).summaries.map { Int($0.connection.sessionResets) }.filter { $0 != 0 }
    ]
}

private func z3eTelemetryEvents(_ postbox: Postbox, host: OfflineAccountCase) throws -> [[Any]] {
    return try host.first(postbox.transaction { transaction -> [[Any]] in
        var events: [[Any]] = []
        transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeAppLogEvents) { entry in
            if let operation = entry.contents as? SynchronizeAppLogEventsOperation, case let .add(_, type, _, data) = operation.content, type.hasPrefix("network_telemetry"), case let .dictionary(fields) = data {
                func number(_ value: JSON?) -> Any {
                    if case let .number(number)? = value {
                        return Int(number)
                    }
                    return NSNull()
                }
                var connection: [String: JSON] = [:]
                if case let .dictionary(values)? = fields["connection"] {
                    connection = values
                }
                events.append([type, number(fields["part"]), number(fields["parts"]), number(fields["failure_count"]), number(connection["session_resets"])])
            }
            return true
        }
        return events
    })
}

func observeLinkedZ3eTelemetryWait(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let tempBase = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    let root = tempBase.appendingPathComponent("z3e-telemetry-\(UUID().uuidString)")
    let writer = root.appendingPathComponent("writer")
    let reader = root.appendingPathComponent("reader")
    let readerStore = reader.appendingPathComponent("network-telemetry")
    try FileManager.default.createDirectory(at: writer, withIntermediateDirectories: true, attributes: nil)
    try FileManager.default.createDirectory(at: readerStore, withIntermediateDirectories: true, attributes: nil)
    defer { try? FileManager.default.removeItem(at: root) }
    var output: [String: Any] = [:]
    try host.withAccount { account, _ in
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary(["network_telemetry_enabled": .bool(true), "network_telemetry_report_interval": .number(3600.0)])
        let stored = configuration
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            updateAppConfiguration(transaction: transaction, { _ in stored })
            return true
        })
        let writing = try z3eTelemetryNetwork(accountId: 5311, basePath: writer.path, appConfiguration: stored, host: host)
        guard let written = writing.telemetry else {
            let completed = Atomic<Bool>(value: false)
            let reports = managedNetworkTelemetryReports(postbox: account.postbox, network: writing).start(completed: {
                _ = completed.swap(true)
            })
            defer { reports.dispose() }
            output = ["recorded": false, "completed": completed.with { $0 }, "events": try z3eTelemetryEvents(account.postbox, host: host)]
            return
        }
        written.sessionReset()
        written.writeSummary()
        written.waitForStore()
        let stateData = try Data(contentsOf: writer.appendingPathComponent("network-telemetry/state.json"))
        var state = try XCTUnwrap(JSONSerialization.jsonObject(with: stateData, options: []) as? [String: Any])
        var period = try XCTUnwrap(state["period"] as? [String: Any])
        period["from_time"] = Date().timeIntervalSince1970 - 7300.0
        state["period"] = period
        try JSONSerialization.data(withJSONObject: state, options: []).write(to: readerStore.appendingPathComponent("state.json"))
        let network = try z3eTelemetryNetwork(accountId: 5312, basePath: reader.path, appConfiguration: stored, host: host)
        let telemetry = try XCTUnwrap(network.telemetry)
        output["recorded"] = true
        output["loaded"] = z3eTelemetryState(telemetry)
        let completed = Atomic<Bool>(value: false)
        let started = CFAbsoluteTimeGetCurrent()
        let reports = managedNetworkTelemetryReports(postbox: account.postbox, network: network).start(completed: {
            _ = completed.swap(true)
        })
        defer { reports.dispose() }
        var events: [[Any]] = []
        var elapsed: CFAbsoluteTime = 0.0
        let deadline = Date(timeIntervalSinceNow: 90.0)
        while true {
            events = try z3eTelemetryEvents(account.postbox, host: host)
            elapsed = CFAbsoluteTimeGetCurrent() - started
            if !events.isEmpty && Date().timeIntervalSince1970 - telemetry.periodStart < 7200.0 {
                break
            }
            guard Date() < deadline else { throw CocoaError(.userCancelled) }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        output["completed"] = completed.with { $0 }
        output["waitedFullDelay"] = elapsed >= 59.0
        output["events"] = events
        output["after"] = z3eTelemetryState(telemetry)
    }
    return output
}
#endif
