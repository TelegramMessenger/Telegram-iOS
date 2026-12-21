import Foundation
import Postbox
import SwiftSignalKit

// The proved history index's switch (D17 of the proved-store design, P9 of the C4a.2 plan): which rules decide an
// anchored chat's history index, Postbox's Swift (`PostboxIndexRules.swift`) or the proved Lean index's (`.lean`). An
// account's Postbox takes them when it opens (`accountWithId`, the notification extension's `standaloneStateManager`),
// before its first write, so a change applies at the next launch; the app and the extension may open one database under
// different rules (latched at different launches), which both write alike (test 5 and its alternation).
//
// The server's `ios_killswitch_disable_proved_history_index` (any value) and Debug Settings ▸ "History index: Swift
// rules [Restart App]" (`ProvedHistoryIndexSettings`, the app's) choose the Swift rules; otherwise the default
// (`provedHistoryIndexDefaultRules`), the proved index since C4a landed (Task 18). The account's own
// store is not open when the rules are chosen, so the main app latches the killswitch in the account manager's shared
// data as each account's configuration is confirmed (`ProvedHistoryIndexKillswitch`), which the open reads.

/// The rules an account's Postbox opens with when neither the killswitch nor the override chooses: the proved Lean
/// index's since C4a landed (C4a.2 Task 18). The Swift rules stay behind the killswitch for one release, then go
/// (`docs/state-sync.md`, rule 31).
let provedHistoryIndexDefaultRules: PostboxIndexRules = .lean

/// The app configuration's killswitch: any value, false and 0 included, chooses the Swift rules.
let provedHistoryIndexKillswitchKey = "ios_killswitch_disable_proved_history_index"

/// Debug Settings' override, the app's (`SharedDataKeys.provedHistoryIndexSettings`): Postbox's Swift rules for every
/// account from the next launch. Honoured in every build; Clear Database keeps it.
public struct ProvedHistoryIndexSettings: Codable, Equatable {
    public var forcesSwiftRules: Bool

    public static var defaultSettings: ProvedHistoryIndexSettings {
        return ProvedHistoryIndexSettings(forcesSwiftRules: false)
    }

    public init(forcesSwiftRules: Bool) {
        self.forcesSwiftRules = forcesSwiftRules
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.forcesSwiftRules = try container.decodeIfPresent(Bool.self, forKey: "forcesSwiftRules") ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(self.forcesSwiftRules, forKey: "forcesSwiftRules")
    }
}

/// Updates the override (Debug Settings); accounts open on it from the next launch.
public func updateProvedHistoryIndexSettings(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (ProvedHistoryIndexSettings) -> ProvedHistoryIndexSettings) -> Signal<Void, NoError> {
    return accountManager.transaction { transaction -> Void in
        transaction.updateSharedData(SharedDataKeys.provedHistoryIndexSettings, { current in
            let previous = current?.get(ProvedHistoryIndexSettings.self) ?? ProvedHistoryIndexSettings.defaultSettings
            return PreferencesEntry(f(previous))
        })
    }
}

/// Whether `appConfiguration` carries the killswitch: any value disables (a killswitch fails toward the Swift rules).
func provedHistoryIndexKillswitchSet(appConfiguration: AppConfiguration) -> Bool {
    guard let data = appConfiguration.data else {
        return false
    }
    return data[provedHistoryIndexKillswitchKey] != nil
}

/// The killswitch as each production account's last confirmed configuration had it, set or not, in the account manager's
/// shared data (`SharedDataKeys.provedHistoryIndexKillswitch`), so the next launch reads it before the account's store
/// opens. Latched while any account's entry is set: accounts that disagree take the Swift rules. A logged-out account's
/// entry gives way once a live account has one, and counts while none has, as the Lean core's server keys do.
struct ProvedHistoryIndexKillswitch: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var accountId: Int64
        var set: Bool

        init(accountId: Int64, set: Bool) {
            self.accountId = accountId
            self.set = set
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: StringCodingKey.self)

            self.accountId = try container.decode(Int64.self, forKey: "accountId")
            self.set = try container.decode(Bool.self, forKey: "set")
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: StringCodingKey.self)

            try container.encode(self.accountId, forKey: "accountId")
            try container.encode(self.set, forKey: "set")
        }
    }

    var entries: [Entry]

    init(entries: [Entry] = []) {
        self.entries = entries
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.entries = try container.decodeIfPresent([Entry].self, forKey: "entries") ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(self.entries, forKey: "entries")
    }

    /// Whether the Swift rules are latched: any entry set.
    var isLatched: Bool {
        return self.entries.contains(where: { $0.set })
    }

    /// The entries that count with these accounts live: a logged-out account's is dropped once a live account has one.
    func keeping(accountIds: Set<Int64>) -> ProvedHistoryIndexKillswitch {
        if !self.entries.contains(where: { accountIds.contains($0.accountId) }) {
            return self
        }
        return ProvedHistoryIndexKillswitch(entries: self.entries.filter { accountIds.contains($0.accountId) })
    }

    /// Records what the server confirmed for a live account, dropping the logged-out accounts' entries; an account that
    /// is gone (a fetch that ended after its logout) records nothing.
    func with(accountId: Int64, set: Bool, accountIds: Set<Int64>) -> ProvedHistoryIndexKillswitch {
        if !accountIds.contains(accountId) {
            return self
        }
        let others = self.entries.filter { $0.accountId != accountId && accountIds.contains($0.accountId) }
        return ProvedHistoryIndexKillswitch(entries: others + [Entry(accountId: accountId, set: set)])
    }
}

/// The rules an account's Postbox opens with: Swift when the override forces them or the killswitch is latched, else
/// `defaultRules`.
func resolveProvedHistoryIndexRules(settings: ProvedHistoryIndexSettings?, killswitchLatched: Bool, defaultRules: PostboxIndexRules) -> PostboxIndexRules {
    if settings?.forcesSwiftRules == true || killswitchLatched {
        return .swift
    }
    return defaultRules
}

/// The rules as an opening account reads them, in the account manager transaction that precedes its Postbox's open (the
/// app's and the notification extension's alike).
func storedProvedHistoryIndexRules(transaction: AccountManagerModifier<TelegramAccountManagerTypes>, defaultRules: PostboxIndexRules = provedHistoryIndexDefaultRules) -> PostboxIndexRules {
    let settings = transaction.getSharedData(SharedDataKeys.provedHistoryIndexSettings)?.get(ProvedHistoryIndexSettings.self)
    let killswitch = transaction.getSharedData(SharedDataKeys.provedHistoryIndexKillswitch)?.get(ProvedHistoryIndexKillswitch.self)
    let latched = killswitch?.keeping(accountIds: networkEngineLiveAccountIds(records: transaction.getRecords())).isLatched ?? false
    return resolveProvedHistoryIndexRules(settings: settings, killswitchLatched: latched, defaultRules: defaultRules)
}

/// Records the killswitch as the server just confirmed it for a production account (the main app's
/// `managedAppConfigurationUpdates`), for the next launch.
func updateProvedHistoryIndexKillswitch(accountManager: AccountManager<TelegramAccountManagerTypes>, accountId: AccountRecordId, appConfiguration: AppConfiguration) -> Signal<Void, NoError> {
    let set = provedHistoryIndexKillswitchSet(appConfiguration: appConfiguration)
    return accountManager.transaction { transaction -> Void in
        let accountIds = networkEngineLiveAccountIds(records: transaction.getRecords())
        transaction.updateSharedData(SharedDataKeys.provedHistoryIndexKillswitch, { current in
            let previous = current?.get(ProvedHistoryIndexKillswitch.self) ?? ProvedHistoryIndexKillswitch()
            let updated = previous.with(accountId: accountId.int64, set: set, accountIds: accountIds)
            if current != nil && updated == previous {
                return current
            }
            if updated.isLatched != previous.isLatched {
                Logger.shared.log("State", "\(provedHistoryIndexKillswitchKey): Swift rules \(updated.isLatched ? "latched" : "lifted") from the next launch")
            }
            return PreferencesEntry(updated)
        })
    }
}
