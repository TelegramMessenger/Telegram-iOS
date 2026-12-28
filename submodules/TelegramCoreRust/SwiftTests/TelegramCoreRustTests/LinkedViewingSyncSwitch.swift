#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias SwitchFields = [String: Any]

private func switchRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func switchField<T>(_ input: SwitchFields, _ key: String) throws -> T {
    try switchRequire(input[key] as? T)
}

private func switchInt(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func switchNull<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func switchEncoded<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return String(decoding: try encoder.encode(value), as: UTF8.self)
}

private func switchDecoded<T: Decodable>(_ type: T.Type, _ text: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(text.utf8))
}

private func switchVariant(_ value: Any?) -> LeanSyncCoreVariant? {
    switchInt(value).flatMap { LeanSyncCoreVariant(rawValue: Int32($0)) }
}

private func switchConfiguration(_ value: Any?) throws -> AppConfiguration {
    guard let fields = value as? SwitchFields else { return .defaultValue }
    let type: String = try switchField(fields, "type")
    let key = "ios_lean_sync_core"
    let data: JSON
    switch type {
    case "number": data = .dictionary([key: .number(try switchField(fields, "value"))])
    case "string": data = .dictionary([key: .string(try switchField(fields, "value"))])
    case "bool": data = .dictionary([key: .bool(try switchField(fields, "value"))])
    case "null": data = .dictionary([key: .null])
    case "array": data = .dictionary([key: .array([.number(2.0)])])
    case "object": data = .dictionary([key: .dictionary([:])])
    case "absent": data = .dictionary([:])
    case "scalar": data = .string("2")
    default: throw CocoaError(.featureUnsupported)
    }
    return AppConfiguration(data: data, hash: 0)
}

private func switchSettings(_ value: Any?) throws -> LeanSyncCoreSettings? {
    guard let text = value as? String else { return nil }
    return try switchDecoded(LeanSyncCoreSettings.self, text)
}

private func switchShared(_ manager: AccountManager<TelegramAccountManagerTypes>, host: OfflineAccountCase) throws -> Any {
    let keys: LeanSyncCoreServerKeys? = try host.first(manager.transaction { transaction in
        transaction.getSharedData(SharedDataKeys.leanSyncCoreServerKeys)?.get(LeanSyncCoreServerKeys.self)
    })
    return switchNull(try keys.map(switchEncoded))
}

private func switchStep(_ step: SwitchFields, account: Account, engine: ScriptedEngine, manager: AccountManager<TelegramAccountManagerTypes>, keys: inout LeanSyncCoreServerKeys, host: OfflineAccountCase) throws -> Any {
    let operation: String = try switchField(step, "op")
    switch operation {
    case "environment":
        if let value = step["value"] as? String {
            setenv("TG_LEAN_SYNC_CORE", value, 1)
        } else {
            unsetenv("TG_LEAN_SYNC_CORE")
        }
        return NSNull()
    case "pathName":
        return switchNull(switchVariant(step["raw"])?.pathName)
    case "decodeSettings":
        do {
            let settings = try switchDecoded(LeanSyncCoreSettings.self, switchField(step, "json"))
            return ["use": switchNull(settings.useLeanSyncCore), "variant": switchNull(settings.variant),
                    "override": switchNull(settings.overrideVariant?.rawValue), "encoded": try switchEncoded(settings)] as SwitchFields
        } catch is DecodingError {
            return "undecodable"
        }
    case "withOverride":
        let settings = LeanSyncCoreSettings.with(overrideVariant: switchVariant(step["value"]))
        return ["encoded": try switchEncoded(settings), "override": switchNull(settings.overrideVariant?.rawValue)] as SwitchFields
    case "defaultSettings":
        return try switchEncoded(LeanSyncCoreSettings.defaultSettings)
    case "decodeKeys":
        do {
            keys = try switchDecoded(LeanSyncCoreServerKeys.self, switchField(step, "json"))
            return try switchEncoded(keys)
        } catch is DecodingError {
            return "undecodable"
        }
    case "keeping":
        let ids: [Int64] = try switchField(step, "accounts")
        return try switchEncoded(keys.keeping(accountIds: Set(ids)))
    case "with", "withEnabled":
        let ids: [Int64] = try switchField(step, "accounts")
        let id = try switchRequire(switchInt(step["id"]))
        if operation == "with" {
            keys = keys.with(accountId: id, variant: try switchRequire(switchVariant(step["variant"])), accountIds: Set(ids))
        } else {
            keys = keys.with(accountId: id, enabled: try switchField(step, "enabled"), accountIds: Set(ids))
        }
        return try switchEncoded(keys)
    case "withLogin", "withLoginEnabled":
        let id = try switchRequire(switchInt(step["id"]))
        if operation == "withLogin" {
            keys = keys.withLogin(accountId: id, variant: try switchRequire(switchVariant(step["variant"])))
        } else {
            keys = keys.withLogin(accountId: id, enabled: try switchField(step, "enabled"))
        }
        return try switchEncoded(keys)
    case "lookup":
        let id = try switchRequire(switchInt(step["id"]))
        return [switchNull(keys.enabled(accountId: id)), switchNull(keys.variant(accountId: id)?.rawValue)]
    case "configuration":
        let configuration = try switchConfiguration(step["configuration"])
        return ["enabled": leanSyncCoreKeyEnabled(appConfiguration: configuration),
                "path": leanSyncCoreKeyVariant(appConfiguration: configuration).rawValue] as SwitchFields
    case "resolve":
        let configuration = try switchConfiguration(step["configuration"])
        let settings = try switchSettings(step["settings"])
        let last = switchVariant(step["last"])
        return ["use": resolveUseLeanSyncCore(appConfiguration: configuration, settings: settings, lastServerKey: last.map { $0 != .old }),
                "path": resolveLeanSyncCoreVariant(appConfiguration: configuration, settings: settings, lastServerKey: last).rawValue] as SwitchFields
    case "record":
        let id = AccountRecordId(rawValue: try switchRequire(switchInt(step["id"])))
        let loggedOut: Bool = try switchField(step, "loggedOut")
        _ = try host.first(manager.transaction { transaction -> Bool in
            transaction.updateRecord(id) { _ in
                AccountRecord(id: id, attributes: loggedOut ? [.loggedOut(LoggedOutAccountAttribute())] : [], temporarySessionId: nil)
            }
            return true
        })
        return NSNull()
    case "updateSettings":
        let value = switchVariant(step["value"])
        let previous = Atomic<String?>(value: nil)
        _ = try host.first(updateLeanSyncCoreSettings(accountManager: manager, { current in
            _ = previous.swap(try? switchEncoded(current))
            return LeanSyncCoreSettings.with(overrideVariant: value)
        }))
        let stored: LeanSyncCoreSettings? = try host.first(manager.transaction { leanSyncCoreSettings(transaction: $0) })
        return [switchNull(previous.with { $0 }), switchNull(try stored.map(switchEncoded))]
    case "serverKey", "serverEnabled", "loginKey", "loginEnabled":
        let id = AccountRecordId(rawValue: try switchRequire(switchInt(step["id"])))
        let signal: Signal<Void, NoError>
        switch operation {
        case "serverKey":
            signal = updateLeanSyncCoreServerKey(accountManager: manager, accountId: id, variant: try switchRequire(switchVariant(step["variant"])))
        case "serverEnabled":
            signal = updateLeanSyncCoreServerKey(accountManager: manager, accountId: id, enabled: try switchField(step, "enabled"))
        case "loginKey":
            signal = updateLeanSyncCoreLoginKey(accountManager: manager, accountId: id, variant: try switchRequire(switchVariant(step["variant"])))
        default:
            signal = updateLeanSyncCoreLoginKey(accountManager: manager, accountId: id, enabled: try switchField(step, "enabled"))
        }
        _ = try host.first(signal)
        return try switchShared(manager, host: host)
    case "stored":
        let configuration: AppConfiguration? = step["configuration"] is SwitchFields ? try switchConfiguration(step["configuration"]) : nil
        let id = try switchRequire(switchInt(step["id"]))
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            transaction.updatePreferencesEntry(key: PreferencesKeys.appConfiguration) { _ in
                configuration.flatMap(PreferencesEntry.init)
            }
            return true
        })
        let inputs = try host.first(manager.transaction { leanSyncCoreSwitchInputs(transaction: $0) })
        return try host.first(account.postbox.transaction { transaction -> SwitchFields in
            ["use": storedUseLeanSyncCore(transaction: transaction, inputs: inputs, accountId: id),
             "path": storedLeanSyncCoreVariant(transaction: transaction, inputs: inputs, accountId: id).rawValue,
             "settings": switchNull(try? inputs.settings.map(switchEncoded)),
             "keys": switchNull(try? inputs.serverKeys.map(switchEncoded))]
        })
    case "fetchLoginKey":
        let id = AccountRecordId(rawValue: try switchRequire(switchInt(step["id"])))
        if let error = step["error"] as? String {
            engine.enqueue("help.getAppConfig", [.error(error)])
        } else {
            let reply: [UInt8] = try switchField(step, "reply")
            engine.enqueue("help.getAppConfig", [.value(Data(reply))])
        }
        let done = try host.terminal(recordLoginLeanSyncCoreKey(accountManager: manager, accountId: id, network: account.network))
        return ["done": done, "keys": try switchShared(manager, host: host),
                "request": switchNull(engine.payloads("help.getAppConfig").last.map { Array($0) })] as SwitchFields
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedViewingSyncSwitch(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let steps: [SwitchFields] = try switchField(input, "steps")
    var trace: [Any] = []
    try host.withAccount { account, engine in
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("viewing-switch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        defer { unsetenv("TG_LEAN_SYNC_CORE") }
        var keys = LeanSyncCoreServerKeys()
        trace = try steps.map { try switchStep($0, account: account, engine: engine, manager: manager, keys: &keys, host: host) }
    }
    return trace
}
#endif
