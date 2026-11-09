import Foundation
import Postbox
import SwiftSignalKit

// The Lean sync core's switch (the M2b plan's decision 8): the app configuration's `ios_lean_sync_core`, read when an
// account is opened (`accountWithId`, and the notification extension's `standaloneStateManager`), so a change applies at
// the next launch, as the Rust engine's kill switch does. Absent or false: the old path. The Debug Settings override
// (`LeanSyncCoreSettings.useLeanSyncCore`) wins in every build: true or false force a path, nil follows the key. The key
// is each account's (its stored app configuration); the override is the app's, in the account manager's shared data as
// the network engine's switch is, so it applies to every account and outlives an account's database (Debug Settings ▸
// Clear Database).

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

/// The path an account's manager is built on: the override when it is set, else the key.
func resolveUseLeanSyncCore(appConfiguration: AppConfiguration, settings: LeanSyncCoreSettings?) -> Bool {
    if let value = settings?.useLeanSyncCore {
        return value
    }
    return leanSyncCoreKeyEnabled(appConfiguration: appConfiguration)
}

/// The switch as an opening account reads it, the same for the app and the notification extension: the key from the
/// account's store, the override (`settings`) from the account manager's, read just before
/// (`leanSyncCoreSettings(transaction:)`).
func storedUseLeanSyncCore(transaction: Transaction, settings: LeanSyncCoreSettings?) -> Bool {
    let appConfiguration = transaction.getPreferencesEntry(key: PreferencesKeys.appConfiguration)?.get(AppConfiguration.self) ?? .defaultValue
    return resolveUseLeanSyncCore(appConfiguration: appConfiguration, settings: settings)
}
