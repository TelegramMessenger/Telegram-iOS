import Foundation

/// Which chat list screen the app opens: `ChatListV2Screen` or today's `ChatListControllerImpl`
/// (docs/superpowers/specs/2026-11-18-chat-list-v2-design.md, section 5).
///
/// v2 is the default (since 2026-11-25): it opens unless the server's killswitch is on, or Debug Settings ▸ "Chat list:
/// legacy screen" keeps the old screen on this device. The killswitch is any value under `appConfigurationKey`, `false`
/// too, as with the app's other killswitches. The decision is made once per process (`ChatListV2Latch`), so a change
/// takes effect at the next launch.
public enum ChatListV2Switch {
    public static let appConfigurationKey = "ios_killswitch_disable_chat_list_v2"

    /// The killswitch as a configuration states it: nil when the configuration is not the server's (the default one a
    /// fresh store has after a login or Clear Database), else whether the key has any value. `appConfigurationValue`
    /// looks a key up in the configuration.
    public static func serverKillswitch(hasServerConfiguration: Bool, appConfigurationValue: (String) -> Any?) -> Bool? {
        if !hasServerConfiguration {
            return nil
        }
        return appConfigurationValue(ChatListV2Switch.appConfigurationKey) != nil
    }

    /// Whether v2 opens. The killswitch is the server's value when the configuration states one, else the last value
    /// the server sent (`ChatListV2SwitchMemory`), else off: a first login on a device opens v2 until the server's
    /// configuration has been seen once.
    public static func opensV2(debugOptOut: Bool, serverKillswitch: Bool?, rememberedKillswitch: Bool?) -> Bool {
        let killswitch = serverKillswitch ?? rememberedKillswitch ?? false
        return !debugOptOut && !killswitch
    }
}

/// The last killswitch value each account's server configuration stated, kept across launches, so that a fresh store
/// (whose configuration is the default until the server's arrives: a login, Clear Database) does not open v2 against
/// the server's wish. Kept per account because every logged-in account writes its stored configuration at launch;
/// callers skip test-server accounts, whose configuration is not production's.
public final class ChatListV2SwitchMemory {
    /// `[String(accountId): Bool]`.
    public static let byAccountUserDefaultsKey = "ChatListV2Switch.killswitchPresentByAccount"
    /// The newest value any account stated, for an account with none of its own (a new login's record).
    public static let newestUserDefaultsKey = "ChatListV2Switch.killswitchPresent"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The account's own last value, else the newest any account stated, else nil (no server configuration seen yet).
    public func remembered(accountId: Int64) -> Bool? {
        if let byAccount = self.defaults.dictionary(forKey: ChatListV2SwitchMemory.byAccountUserDefaultsKey), let value = byAccount["\(accountId)"] as? Bool {
            return value
        }
        if self.defaults.object(forKey: ChatListV2SwitchMemory.newestUserDefaultsKey) == nil {
            return nil
        }
        return self.defaults.bool(forKey: ChatListV2SwitchMemory.newestUserDefaultsKey)
    }

    public func remember(_ killswitchPresent: Bool, accountId: Int64) {
        var byAccount = self.defaults.dictionary(forKey: ChatListV2SwitchMemory.byAccountUserDefaultsKey) ?? [:]
        if byAccount["\(accountId)"] as? Bool != killswitchPresent {
            byAccount["\(accountId)"] = killswitchPresent
            self.defaults.set(byAccount, forKey: ChatListV2SwitchMemory.byAccountUserDefaultsKey)
        }
        if self.defaults.object(forKey: ChatListV2SwitchMemory.newestUserDefaultsKey) as? Bool != killswitchPresent {
            self.defaults.set(killswitchPresent, forKey: ChatListV2SwitchMemory.newestUserDefaultsKey)
        }
    }
}

/// The decision made once per process: the first `decide` computes it, every later one returns it. Account switches,
/// temporary account contexts and later opens reuse it, so one navigation stack never mixes the two screens.
public final class ChatListV2Latch {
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
