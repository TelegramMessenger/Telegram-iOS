#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private struct Empty: Codable {
}

private func configuration(_ value: Any?) -> AppConfiguration {
    guard let fields = value as? Fields else {
        return AppConfiguration(data: nil, hash: 0)
    }
    var data: [String: JSON] = [:]
    for (key, value) in fields {
        data[key] = .number((value as! NSNumber).doubleValue)
    }
    return AppConfiguration(data: .dictionary(data), hash: 0)
}

private func rules(_ value: PostboxIndexRules) -> String {
    switch value {
    case .swift:
        return "swift"
    case .lean:
        return "lean"
    default:
        return "other"
    }
}

private func writes(_ value: ProvedHistoryWrites) -> String {
    switch value {
    case .swift:
        return "swift"
    case .lean:
        return "lean"
    case .checked:
        return "checked"
    }
}

private func writesValue(_ value: Any?) -> ProvedHistoryWrites {
    switch value as! String {
    case "swift":
        return .swift
    case "lean":
        return .lean
    default:
        return .checked
    }
}

private func killswitch(_ value: ProvedHistoryIndexKillswitch?) -> Any {
    guard let value else {
        return NSNull()
    }
    return [value.entries.map { [$0.accountId, $0.set] as [Any] }, value.isLatched] as [Any]
}

func observeLinkedStatemoreSwitches(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    let previous = ProvedHistoryWrites.current
    defer { ProvedHistoryWrites.set(previous) }
    try host.withAccount { account, _ in
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/switch-manager", isTemporary: true, isReadOnly: false, useCaches: false,
            removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        func shared(_ key: ValueBoxKey) throws -> PreferencesEntry? {
            try host.first(manager.transaction { transaction -> PreferencesEntry? in
                transaction.getSharedData(key)
            })
        }
        for step in input["steps"] as! [Fields] {
            let which = step["which"] as? String
            switch step["op"] as! String {
            case "defaults":
                trace.append([
                    ProvedHistoryIndexSettings.defaultSettings.forcesSwiftRules,
                    ProvedHistoryWritesSettings.defaultSettings.forcesSwift,
                    StateSyncDebugSettings.defaultSettings.ptsTotalLimitOverride.map { $0 as Any } ?? NSNull(),
                    rules(provedHistoryIndexDefaultRules),
                    writes(provedHistoryWritesDefault),
                    provedHistoryIndexKillswitchKey,
                    provedHistoryWritesKillswitchKey
                ] as [Any])
            case "decodeEmpty":
                let entry = PreferencesEntry(Empty())!
                trace.append([
                    entry.get(ProvedHistoryIndexSettings.self)!.forcesSwiftRules,
                    entry.get(ProvedHistoryWritesSettings.self)!.forcesSwift,
                    entry.get(StateSyncDebugSettings.self)!.ptsTotalLimitOverride.map { $0 as Any } ?? NSNull(),
                    killswitch(entry.get(ProvedHistoryIndexKillswitch.self))
                ] as [Any])
            case "record":
                let id = AccountRecordId(rawValue: (step["id"] as! NSNumber).int64Value)
                let loggedOut = step["loggedOut"] as! Bool
                _ = try host.first(manager.transaction { transaction -> Bool in
                    transaction.updateRecord(id) { _ in
                        AccountRecord(id: id, attributes: loggedOut ? [.loggedOut(LoggedOutAccountAttribute())] : [], temporarySessionId: nil)
                    }
                    return true
                })
            case "override":
                let forces = step["forces"] as! Bool
                if which == "index" {
                    _ = try host.first(updateProvedHistoryIndexSettings(accountManager: manager, { current in
                        var updated = current
                        updated.forcesSwiftRules = forces
                        return updated
                    }))
                    trace.append(try shared(SharedDataKeys.provedHistoryIndexSettings)!.get(ProvedHistoryIndexSettings.self)!.forcesSwiftRules)
                } else {
                    _ = try host.first(updateProvedHistoryWritesSettings(accountManager: manager, { current in
                        var updated = current
                        updated.forcesSwift = forces
                        return updated
                    }))
                    trace.append(try shared(SharedDataKeys.provedHistoryWritesSettings)!.get(ProvedHistoryWritesSettings.self)!.forcesSwift)
                }
            case "confirm":
                let accountId = AccountRecordId(rawValue: (step["account"] as! NSNumber).int64Value)
                let appConfiguration = configuration(step["data"])
                if which == "index" {
                    _ = try host.first(updateProvedHistoryIndexKillswitch(accountManager: manager, accountId: accountId, appConfiguration: appConfiguration))
                    trace.append(killswitch(try shared(SharedDataKeys.provedHistoryIndexKillswitch)?.get(ProvedHistoryIndexKillswitch.self)))
                } else {
                    _ = try host.first(updateProvedHistoryWritesKillswitch(accountManager: manager, accountId: accountId, appConfiguration: appConfiguration))
                    trace.append(killswitch(try shared(SharedDataKeys.provedHistoryWritesKillswitch)?.get(ProvedHistoryIndexKillswitch.self)))
                }
            case "stored":
                trace.append(try host.first(manager.transaction { transaction -> [String] in
                    [rules(storedProvedHistoryIndexRules(transaction: transaction)), writes(storedProvedHistoryWrites(transaction: transaction))]
                }))
            case "storedWith":
                trace.append(try host.first(manager.transaction { transaction -> [String] in
                    [rules(storedProvedHistoryIndexRules(transaction: transaction, defaultRules: .swift)), writes(storedProvedHistoryWrites(transaction: transaction, defaultWrites: .checked))]
                }))
            case "toRun":
                let environment = step["environment"] as! [String: String]
                trace.append(writes(provedHistoryWritesToRun(read: writesValue(step["read"]), environment: environment)))
            case "adopt":
                trace.append(writes(adoptProvedHistoryWrites(read: writesValue(step["read"]))))
            case "debug":
                let limit = (step["limit"] as? NSNumber)?.int32Value
                _ = try host.terminal(updateStateSyncDebugSettings(engine: TelegramEngine(account: account), { current in
                    var updated = current
                    updated.ptsTotalLimitOverride = limit
                    return updated
                }))
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    transaction.getPreferencesEntry(key: PreferencesKeys.stateSyncDebugSettings)?.get(StateSyncDebugSettings.self)?.ptsTotalLimitOverride.map { $0 as Any } ?? "none"
                }))
            default:
                preconditionFailure()
            }
        }
    }
    return ["trace": trace]
}
#endif
