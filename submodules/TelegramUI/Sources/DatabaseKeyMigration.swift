import Foundation
import SwiftSignalKit
import TelegramCore
import DatabaseKey

/// The main app's move of the database key between `.tempkey` and the keychain, with the login keys outside the
/// databases sealed or plain to match (`performDatabaseKeyMove`, `submodules/DatabaseKey/CLAUDE.md`). Main app only:
/// `SharedAccountContextImpl` owns it and runs it once the accounts have opened, and an app configuration with the kill
/// switch on runs it again mid-session (`AccountContextImpl`).
final class DatabaseKeyMigration {
    /// The server's kill switch: any value turns it on.
    static let killSwitchKey = "ios_killswitch_database_key_keychain"

    /// `TG_DATABASE_KEY_KILLSWITCH=1` in the launch environment turns the kill switch on, in debug builds only.
    #if DEBUG
    static let debugKillSwitchOverride: Bool = ProcessInfo.processInfo.environment["TG_DATABASE_KEY_KILLSWITCH"] == "1"
    #else
    static let debugKillSwitchOverride: Bool = false
    #endif

    private let queue = Queue(name: "org.telegram.DatabaseKeyMigration", qos: .utility)
    private let rootPath: String
    private let baseAppBundleId: String
    /// The 48 bytes this launch resolved, which its databases and its account manager's login keys use. A move that
    /// finds another key moves nothing (`performDatabaseKeyMove`).
    private let resolvedKey: Data
    private let accountManager: AccountManager<TelegramAccountManagerTypes>

    init(rootPath: String, baseAppBundleId: String, resolvedKey: Data, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        self.rootPath = rootPath
        self.baseAppBundleId = baseAppBundleId
        self.resolvedKey = resolvedKey
        self.accountManager = accountManager
    }

    /// Runs the move on this migration's serial queue, never on the caller's. Each step is logged.
    func run(killSwitch: Bool) {
        let rootPath = self.rootPath
        let baseAppBundleId = self.baseAppBundleId
        let resolvedKey = self.resolvedKey
        let accountManager = self.accountManager
        self.queue.async {
            let log: (String) -> Void = { line in
                Logger.shared.log("DatabaseKey", line)
            }
            let done = performDatabaseKeyMove(files: DatabaseKeyFiles(rootPath: rootPath), keychain: SystemDatabaseKeychain(baseAppBundleId: baseAppBundleId), killSwitch: killSwitch, resolvedKey: resolvedKey, loginKeys: { sealed in
                // `setLoginKeysSealed` runs on the account manager's queue, never this one, so waiting here cannot
                // deadlock. It logs and absorbs its own failed writes: a copy left plain stays readable without the key,
                // and the next launch's move seals it again.
                let semaphore = DispatchSemaphore(value: 0)
                let disposable = accountManager.setLoginKeysSealed(sealed).start(completed: {
                    semaphore.signal()
                })
                semaphore.wait()
                disposable.dispose()
                return true
            }, log: log)
            log("DatabaseKey: move with the switch \(killSwitch ? "on" : "off") ended after \(done.count) steps")
            deleteNotificationsKeyFiles(rootPath: rootPath, log: log)
        }
    }
}

/// `account-*/notificationsKey` held an account's notification key in plaintext beside its database. Nothing on iOS
/// reads it any more (`Account.swift` writes it on macOS only).
private func deleteNotificationsKeyFiles(rootPath: String, log: (String) -> Void) {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: rootPath) else {
        return
    }
    for name in names.sorted() where name.hasPrefix("account-") {
        let path = ((rootPath as NSString).appendingPathComponent(name) as NSString).appendingPathComponent("notificationsKey")
        if unlink(path) == 0 {
            log("DatabaseKey: deleted \(name)/notificationsKey")
        } else {
            let code = errno
            if code != ENOENT {
                log("DatabaseKey: \(name)/notificationsKey cannot be deleted (errno \(code))")
            }
        }
    }
}
