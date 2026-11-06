import Foundation
import Postbox

/// The Lean sync core's switch (the M2b plan's decision 8): the app configuration's `ios_lean_sync_core`, read when an
/// account is opened (`accountWithId`, and the notification extension's `standaloneStateManager`), so a change applies
/// at the next launch, as the Rust engine's kill switch does. Absent or false: the old path. In DEBUG builds the Debug
/// Settings override (`StateSyncDebugSettings.useLeanSyncCore`) wins: true or false force a path, nil follows the key;
/// release builds never read it.
enum LeanSyncCoreSwitch {
    /// Whether the Debug Settings override counts: DEBUG builds only. `Tests/StateSync` sets it to check a release
    /// build's resolution.
    static var honorsDebugOverride: Bool = {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }()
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

/// The path an account's manager is built on: the override when it counts and is set, else the key.
func resolveUseLeanSyncCore(appConfiguration: AppConfiguration, debugSettings: StateSyncDebugSettings?, honorsDebugOverride: Bool = LeanSyncCoreSwitch.honorsDebugOverride) -> Bool {
    if honorsDebugOverride, let value = debugSettings?.useLeanSyncCore {
        return value
    }
    return leanSyncCoreKeyEnabled(appConfiguration: appConfiguration)
}

/// The switch as the account's store holds it (its app configuration and Debug Settings), the same for the app and the
/// notification extension.
func storedUseLeanSyncCore(transaction: Transaction) -> Bool {
    let appConfiguration = transaction.getPreferencesEntry(key: PreferencesKeys.appConfiguration)?.get(AppConfiguration.self) ?? .defaultValue
    let debugSettings = transaction.getPreferencesEntry(key: PreferencesKeys.stateSyncDebugSettings)?.get(StateSyncDebugSettings.self)
    return resolveUseLeanSyncCore(appConfiguration: appConfiguration, debugSettings: debugSettings)
}
