import Foundation
import Postbox
import SwiftSignalKit

// The proved history writes' switch (phase C4b.2b): who writes a fill's commit, a dialogs answer's tops, the account
// reset's history writes, a channel's previous-state write and the comments opener's close, today's Swift writers or the
// proved Lean writes (`ProvedHistoryWrites`, `ProvedHistoryWrites.swift`). Read with the history index's rules in the
// account manager transaction that precedes an account's Postbox open (`accountPostboxOpening`), and adopted once per
// process, by the first account that opens (the app's or the notification extension's), so a change applies at the next
// launch.
//
// The server's `ios_killswitch_disable_proved_history_writes` (any value) and Debug Settings ▸ "History writes: Swift
// [Restart App]" (`ProvedHistoryWritesSettings`, the app's) choose the Swift writers; otherwise the default
// (`provedHistoryWritesDefault`). The killswitch is latched in the account manager's shared data as each account's
// configuration is confirmed, as the index's is (`ProvedHistoryIndexKillswitch`, the same latch under its own key).
// A test process's `PROVED_HISTORY_WRITES` wins over all of it.

/// The writes an account's Postbox runs when neither the killswitch nor the override chooses: the proved Lean writes, since
/// the owner's word after C4b.2b's gate (2026-12-15). The Swift writers stay behind the killswitch for one release, then go
/// (`docs/state-sync.md`, rule 31).
let provedHistoryWritesDefault: ProvedHistoryWrites = .lean

/// The app configuration's killswitch: any value, false and 0 included, chooses the Swift writers.
let provedHistoryWritesKillswitchKey = "ios_killswitch_disable_proved_history_writes"

/// Debug Settings' override, the app's (`SharedDataKeys.provedHistoryWritesSettings`): the Swift writers from the next
/// launch. Honoured in every build; Clear Database keeps it.
public struct ProvedHistoryWritesSettings: Codable, Equatable {
    public var forcesSwift: Bool

    public static var defaultSettings: ProvedHistoryWritesSettings {
        return ProvedHistoryWritesSettings(forcesSwift: false)
    }

    public init(forcesSwift: Bool) {
        self.forcesSwift = forcesSwift
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.forcesSwift = try container.decodeIfPresent(Bool.self, forKey: "forcesSwift") ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(self.forcesSwift, forKey: "forcesSwift")
    }
}

/// Updates the override (Debug Settings); the writes follow it from the next launch.
public func updateProvedHistoryWritesSettings(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (ProvedHistoryWritesSettings) -> ProvedHistoryWritesSettings) -> Signal<Void, NoError> {
    return accountManager.transaction { transaction -> Void in
        transaction.updateSharedData(SharedDataKeys.provedHistoryWritesSettings, { current in
            let previous = current?.get(ProvedHistoryWritesSettings.self) ?? ProvedHistoryWritesSettings.defaultSettings
            return PreferencesEntry(f(previous))
        })
    }
}

/// Whether `appConfiguration` carries the killswitch: any value disables (a killswitch fails toward the Swift writers).
func provedHistoryWritesKillswitchSet(appConfiguration: AppConfiguration) -> Bool {
    guard let data = appConfiguration.data else {
        return false
    }
    return data[provedHistoryWritesKillswitchKey] != nil
}

/// The writes: Swift when the override forces them or the killswitch is latched, else `defaultWrites`.
func resolveProvedHistoryWrites(settings: ProvedHistoryWritesSettings?, killswitchLatched: Bool, defaultWrites: ProvedHistoryWrites) -> ProvedHistoryWrites {
    if settings?.forcesSwift == true || killswitchLatched {
        return .swift
    }
    return defaultWrites
}

/// The writes as an opening account reads them, in the account manager transaction that precedes its Postbox's open.
func storedProvedHistoryWrites(transaction: AccountManagerModifier<TelegramAccountManagerTypes>, defaultWrites: ProvedHistoryWrites = provedHistoryWritesDefault) -> ProvedHistoryWrites {
    let settings = transaction.getSharedData(SharedDataKeys.provedHistoryWritesSettings)?.get(ProvedHistoryWritesSettings.self)
    let killswitch = transaction.getSharedData(SharedDataKeys.provedHistoryWritesKillswitch)?.get(ProvedHistoryIndexKillswitch.self)
    let latched = killswitch?.keeping(accountIds: networkEngineLiveAccountIds(records: transaction.getRecords())).isLatched ?? false
    return resolveProvedHistoryWrites(settings: settings, killswitchLatched: latched, defaultWrites: defaultWrites)
}

/// Records the killswitch as the server just confirmed it for a production account (the main app's
/// `managedAppConfigurationUpdates`), for the next launch.
func updateProvedHistoryWritesKillswitch(accountManager: AccountManager<TelegramAccountManagerTypes>, accountId: AccountRecordId, appConfiguration: AppConfiguration) -> Signal<Void, NoError> {
    let set = provedHistoryWritesKillswitchSet(appConfiguration: appConfiguration)
    return accountManager.transaction { transaction -> Void in
        let accountIds = networkEngineLiveAccountIds(records: transaction.getRecords())
        transaction.updateSharedData(SharedDataKeys.provedHistoryWritesKillswitch, { current in
            let previous = current?.get(ProvedHistoryIndexKillswitch.self) ?? ProvedHistoryIndexKillswitch()
            let updated = previous.with(accountId: accountId.int64, set: set, accountIds: accountIds)
            if current != nil && updated == previous {
                return current
            }
            if updated.isLatched != previous.isLatched {
                Logger.shared.log("State", "\(provedHistoryWritesKillswitchKey): Swift writes \(updated.isLatched ? "latched" : "lifted") from the next launch")
            }
            return PreferencesEntry(updated)
        })
    }
}

/// The writes a process runs, given what its first opening account read: a test's `PROVED_HISTORY_WRITES` wins.
func provedHistoryWritesToRun(read: ProvedHistoryWrites, environment: [String: String] = ProcessInfo.processInfo.environment) -> ProvedHistoryWrites {
    return ProvedHistoryWrites.fromEnvironment(environment) ?? read
}

private let provedHistoryWritesAdopted = Atomic<Bool>(value: false)

/// Sets the process's writes from the first account that opens (`accountPostboxOpening`); later opens keep them, so the
/// writes change only at a launch. Returns the writes the process runs.
@discardableResult
func adoptProvedHistoryWrites(read: ProvedHistoryWrites) -> ProvedHistoryWrites {
    if !provedHistoryWritesAdopted.swap(true) {
        let writes = provedHistoryWritesToRun(read: read)
        ProvedHistoryWrites.set(writes)
        Logger.shared.log("State", "history writes: \(writes) for this process")
    }
    return ProvedHistoryWrites.current
}
