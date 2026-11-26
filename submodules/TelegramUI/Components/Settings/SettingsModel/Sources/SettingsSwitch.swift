import Foundation

/// Which Settings tab the app builds: Settings v2 (`SettingsScreen`) or today's `PeerInfoScreenImpl(isSettings: true)`
/// (docs/superpowers/specs/2026-11-20-settings-v2-design.md §4.8). As `ChatListV2Switch` was before it became the
/// default: v2 only with Debug Settings ▸ "Settings v2" on and the server's killswitch off (any value under
/// `appConfigurationKey`, `false` too); decided once per process (`SettingsV2Latch`), so a change takes effect at the
/// next launch.
public enum SettingsV2Switch {
    public static let appConfigurationKey = "ios_killswitch_disable_settings_v2"

    /// The killswitch as a configuration states it: nil when the configuration is not the server's, else whether the key
    /// has any value.
    public static func serverKillswitch(hasServerConfiguration: Bool, appConfigurationValue: (String) -> Any?) -> Bool? {
        if !hasServerConfiguration {
            return nil
        }
        return appConfigurationValue(SettingsV2Switch.appConfigurationKey) != nil
    }

    /// Whether v2 opens: the server's killswitch when stated, else the last one remembered, else off.
    public static func opensV2(debugFlag: Bool, serverKillswitch: Bool?, rememberedKillswitch: Bool?) -> Bool {
        let killswitch = serverKillswitch ?? rememberedKillswitch ?? false
        return debugFlag && !killswitch
    }
}

/// The last killswitch value each account's server configuration stated, kept across launches (as
/// `ChatListV2SwitchMemory`).
public final class SettingsV2SwitchMemory {
    /// `[String(accountId): Bool]`.
    public static let byAccountUserDefaultsKey = "SettingsV2Switch.killswitchPresentByAccount"
    /// The newest value any account stated, for an account with none of its own.
    public static let newestUserDefaultsKey = "SettingsV2Switch.killswitchPresent"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func remembered(accountId: Int64) -> Bool? {
        if let byAccount = self.defaults.dictionary(forKey: SettingsV2SwitchMemory.byAccountUserDefaultsKey), let value = byAccount["\(accountId)"] as? Bool {
            return value
        }
        if self.defaults.object(forKey: SettingsV2SwitchMemory.newestUserDefaultsKey) == nil {
            return nil
        }
        return self.defaults.bool(forKey: SettingsV2SwitchMemory.newestUserDefaultsKey)
    }

    public func remember(_ killswitchPresent: Bool, accountId: Int64) {
        var byAccount = self.defaults.dictionary(forKey: SettingsV2SwitchMemory.byAccountUserDefaultsKey) ?? [:]
        if byAccount["\(accountId)"] as? Bool != killswitchPresent {
            byAccount["\(accountId)"] = killswitchPresent
            self.defaults.set(byAccount, forKey: SettingsV2SwitchMemory.byAccountUserDefaultsKey)
        }
        if self.defaults.object(forKey: SettingsV2SwitchMemory.newestUserDefaultsKey) as? Bool != killswitchPresent {
            self.defaults.set(killswitchPresent, forKey: SettingsV2SwitchMemory.newestUserDefaultsKey)
        }
    }
}

/// The decision made once per process: the first `decide` computes it, every later one returns it.
public final class SettingsV2Latch {
    public private(set) var decision: Bool?

    public init() {
    }

    public func decide(_ compute: () -> Bool) -> Bool {
        if let decision = self.decision {
            return decision
        }
        let decision = compute()
        self.decision = decision
        return decision
    }
}
