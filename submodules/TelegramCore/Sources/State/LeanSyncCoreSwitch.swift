import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

// The Lean sync core's switch (the M2b plan's decision 8): the app configuration's `ios_lean_sync_core`, read when an
// account is opened (`accountWithId`, and the notification extension's `standaloneStateManager`), so a change applies at
// the next launch, as the Rust engine's kill switch does. Absent or false: the old path. The Debug Settings override
// (`LeanSyncCoreSettings.useLeanSyncCore`) wins in every build: true or false force a path, nil follows the key. The key
// is each account's (its stored app configuration); the override is the app's, in the account manager's shared data as
// the network engine's switch is, so it applies to every account and outlives an account's database (Debug Settings ▸
// Clear Database). An account whose store holds no configuration yet opens on the key its last configuration had, kept in
// the account manager too (`LeanSyncCoreServerKeys`), else on the newest any account got.

/// Debug Settings' override of `ios_lean_sync_core`, the app's (`SharedDataKeys.leanSyncCoreSettings`): true and false
/// force a path for every account, nil (the default) follows each account's key. Honoured in every build.
public struct LeanSyncCoreSettings: Codable, Equatable {
    public var useLeanSyncCore: Bool?

    public static var defaultSettings: LeanSyncCoreSettings {
        return LeanSyncCoreSettings(useLeanSyncCore: nil)
    }

    public init(useLeanSyncCore: Bool?) {
        self.useLeanSyncCore = useLeanSyncCore
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.useLeanSyncCore = try container.decodeIfPresent(Bool.self, forKey: "useLeanSyncCore")
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encodeIfPresent(self.useLeanSyncCore, forKey: "useLeanSyncCore")
    }
}

/// Updates the override (Debug Settings); accounts open on it from the next launch.
public func updateLeanSyncCoreSettings(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (LeanSyncCoreSettings) -> LeanSyncCoreSettings) -> Signal<Void, NoError> {
    return accountManager.transaction { transaction -> Void in
        transaction.updateSharedData(SharedDataKeys.leanSyncCoreSettings, { current in
            let previous = current?.get(LeanSyncCoreSettings.self) ?? LeanSyncCoreSettings.defaultSettings
            return PreferencesEntry(f(previous))
        })
    }
}

/// The override as the account manager holds it, read in the account manager transaction that opens an account.
func leanSyncCoreSettings(transaction: AccountManagerModifier<TelegramAccountManagerTypes>) -> LeanSyncCoreSettings? {
    return transaction.getSharedData(SharedDataKeys.leanSyncCoreSettings)?.get(LeanSyncCoreSettings.self)
}

/// `ios_lean_sync_core`: true, a non-zero number, "1", "true" and "yes" are on; anything else (absent, false, 0, null,
/// another string, an array or object) is off. It turns a path on, so it fails closed, unlike a kill switch such as
/// `mtproto_engine_rust_disabled`, whose unknown values disable.
func leanSyncCoreKeyEnabled(appConfiguration: AppConfiguration) -> Bool {
    guard let data = appConfiguration.data, let value = data["ios_lean_sync_core"] else {
        return false
    }
    switch value {
    case let value as Bool:
        return value
    case let value as Int:
        return value != 0
    case let value as Double:
        return value != 0.0
    case let value as String:
        return ["1", "true", "yes"].contains(value.lowercased())
    default:
        return false
    }
}

/// `ios_lean_sync_core` as each production account last got it from the server (the main app's
/// `managedAppConfigurationUpdates`), false too, newest last, in the account manager's shared data
/// (`SharedDataKeys.leanSyncCoreServerKeys`), so it outlives an account's database. An account whose store holds no
/// configuration (Debug Settings ▸ Clear Database; a login, whose record keeps its id) opens on its own last key, else
/// on the newest any account got. A logged-out account's key counts while no live account has one (a login after the
/// last account logged out), as the network engine's server flags do (`NetworkEngineState`). A login has no account
/// record until it completes (`switchToAuthorizedAccount`, under the login's id), so the key it got before authorization
/// (`recordLoginLeanSyncCoreKey`) is kept apart (`login`): it decides that account's first launch and gives way to the
/// account's own key.
struct LeanSyncCoreServerKeys: Codable, Equatable {
    struct Key: Codable, Equatable {
        var accountId: Int64
        var enabled: Bool

        init(accountId: Int64, enabled: Bool) {
            self.accountId = accountId
            self.enabled = enabled
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: StringCodingKey.self)

            self.accountId = try container.decode(Int64.self, forKey: "accountId")
            self.enabled = try container.decode(Bool.self, forKey: "enabled")
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: StringCodingKey.self)

            try container.encode(self.accountId, forKey: "accountId")
            try container.encode(self.enabled, forKey: "enabled")
        }
    }

    var keys: [Key]
    var login: Key?

    init(keys: [Key] = [], login: Key? = nil) {
        self.keys = keys
        self.login = login
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.keys = try container.decodeIfPresent([Key].self, forKey: "keys") ?? []
        self.login = try container.decodeIfPresent(Key.self, forKey: "login")
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(self.keys, forKey: "keys")
        try container.encodeIfPresent(self.login, forKey: "login")
    }

    /// The keys that count with these accounts live: a logged-out account's is dropped once a live account has one.
    func keeping(accountIds: Set<Int64>) -> LeanSyncCoreServerKeys {
        if !self.keys.contains(where: { accountIds.contains($0.accountId) }) {
            return self
        }
        return LeanSyncCoreServerKeys(keys: self.keys.filter { accountIds.contains($0.accountId) }, login: self.login)
    }

    /// Records what the server told a live account as the newest key, dropping the logged-out accounts' keys, and the
    /// login's key once it is this account's; an account that is gone (a fetch that ended after its logout) records
    /// nothing.
    func with(accountId: Int64, enabled: Bool, accountIds: Set<Int64>) -> LeanSyncCoreServerKeys {
        if !accountIds.contains(accountId) {
            return self
        }
        let others = self.keys.filter { $0.accountId != accountId && accountIds.contains($0.accountId) }
        return LeanSyncCoreServerKeys(keys: others + [Key(accountId: accountId, enabled: enabled)], login: self.login?.accountId == accountId ? nil : self.login)
    }

    /// Records what the server told a login, before it has an account record.
    func withLogin(accountId: Int64, enabled: Bool) -> LeanSyncCoreServerKeys {
        return LeanSyncCoreServerKeys(keys: self.keys, login: Key(accountId: accountId, enabled: enabled))
    }

    /// The key an account without a configuration opens on: its own last one, else the one it got as a login, else the
    /// newest any account got, else the last login's.
    func enabled(accountId: Int64) -> Bool? {
        if let own = self.keys.last(where: { $0.accountId == accountId }) {
            return own.enabled
        }
        if let login = self.login, login.accountId == accountId {
            return login.enabled
        }
        return self.keys.last?.enabled ?? self.login?.enabled
    }
}

/// What an opening account reads from the account manager, in the transaction that opens it: the override and the
/// accounts' last keys, pruned against the accounts still there.
struct LeanSyncCoreSwitchInputs {
    let settings: LeanSyncCoreSettings?
    let serverKeys: LeanSyncCoreServerKeys?
}

func leanSyncCoreSwitchInputs(transaction: AccountManagerModifier<TelegramAccountManagerTypes>) -> LeanSyncCoreSwitchInputs {
    let serverKeys = transaction.getSharedData(SharedDataKeys.leanSyncCoreServerKeys)?.get(LeanSyncCoreServerKeys.self)
    return LeanSyncCoreSwitchInputs(
        settings: leanSyncCoreSettings(transaction: transaction),
        serverKeys: serverKeys?.keeping(accountIds: networkEngineLiveAccountIds(records: transaction.getRecords()))
    )
}

/// Records the key `help.getAppConfig` just confirmed for a production account (the main app's
/// `managedAppConfigurationUpdates`).
func updateLeanSyncCoreServerKey(accountManager: AccountManager<TelegramAccountManagerTypes>, accountId: AccountRecordId, enabled: Bool) -> Signal<Void, NoError> {
    return accountManager.transaction { transaction -> Void in
        let accountIds = networkEngineLiveAccountIds(records: transaction.getRecords())
        transaction.updateSharedData(SharedDataKeys.leanSyncCoreServerKeys, { current in
            let previous = current?.get(LeanSyncCoreServerKeys.self) ?? LeanSyncCoreServerKeys()
            let updated = previous.with(accountId: accountId.int64, enabled: enabled, accountIds: accountIds)
            if current != nil && updated == previous {
                return current
            }
            return PreferencesEntry(updated)
        })
    }
}

/// Records the key a login got before authorization (`recordLoginLeanSyncCoreKey`), under the login's record id.
func updateLeanSyncCoreLoginKey(accountManager: AccountManager<TelegramAccountManagerTypes>, accountId: AccountRecordId, enabled: Bool) -> Signal<Void, NoError> {
    return accountManager.transaction { transaction -> Void in
        transaction.updateSharedData(SharedDataKeys.leanSyncCoreServerKeys, { current in
            let previous = current?.get(LeanSyncCoreServerKeys.self) ?? LeanSyncCoreServerKeys()
            let updated = previous.withLogin(accountId: accountId.int64, enabled: enabled)
            if current != nil && updated == previous {
                return current
            }
            return PreferencesEntry(updated)
        })
    }
}

/// A login's key (`UnauthorizedAccount`, production): `help.getAppConfig`, which the server answers over an
/// unauthenticated connection, asked once, and its `ios_lean_sync_core` recorded for the login's record id, which the
/// account keeps; so a new install's first authorized launch, whose store holds no configuration yet, opens on the
/// server's word. The configuration itself is not stored: a login's store keeps none. An error records nothing.
func recordLoginLeanSyncCoreKey(accountManager: AccountManager<TelegramAccountManagerTypes>, accountId: AccountRecordId, network: Network) -> Signal<Void, NoError> {
    return network.request(Api.functions.help.getAppConfig(hash: 0))
    |> map(Optional.init)
    |> `catch` { error -> Signal<Api.help.AppConfig?, NoError> in
        Logger.shared.log("State", "login: help.getAppConfig failed (\(error.errorCode) \(error.errorDescription ?? "")); no Lean sync core key recorded")
        return .single(nil)
    }
    |> mapToSignal { result -> Signal<Void, NoError> in
        guard let result, case let .appConfig(appConfigData) = result, let data = JSON(apiJson: appConfigData.config) else {
            return .complete()
        }
        let enabled = leanSyncCoreKeyEnabled(appConfiguration: AppConfiguration(data: data, hash: appConfigData.hash))
        Logger.shared.log("State", "login: help.getAppConfig answered; ios_lean_sync_core \(enabled), recorded for the account")
        return updateLeanSyncCoreLoginKey(accountManager: accountManager, accountId: accountId, enabled: enabled)
    }
}

/// The path an account's manager is built on: the override when it is set; else, for a store that holds no
/// configuration, the account's last key (`lastServerKey`, from `LeanSyncCoreServerKeys`) when there is one; else the
/// store's key.
func resolveUseLeanSyncCore(appConfiguration: AppConfiguration, settings: LeanSyncCoreSettings?, lastServerKey: Bool?) -> Bool {
    if let value = settings?.useLeanSyncCore {
        return value
    }
    if appConfiguration.data == nil, let lastServerKey {
        return lastServerKey
    }
    return leanSyncCoreKeyEnabled(appConfiguration: appConfiguration)
}

/// The switch as an opening account reads it, the same for the app and the notification extension: the key from the
/// account's store, the override and the accounts' last keys from the account manager's, read just before
/// (`leanSyncCoreSwitchInputs(transaction:)`).
func storedUseLeanSyncCore(transaction: Transaction, inputs: LeanSyncCoreSwitchInputs, accountId: Int64) -> Bool {
    let appConfiguration = transaction.getPreferencesEntry(key: PreferencesKeys.appConfiguration)?.get(AppConfiguration.self) ?? .defaultValue
    return resolveUseLeanSyncCore(appConfiguration: appConfiguration, settings: inputs.settings, lastServerKey: inputs.serverKeys?.enabled(accountId: accountId))
}
