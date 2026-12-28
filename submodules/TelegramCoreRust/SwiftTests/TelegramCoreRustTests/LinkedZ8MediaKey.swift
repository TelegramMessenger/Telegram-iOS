#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
import sqlcipher
@testable import TelegramCore

private func z8Sql(_ path: String, _ statement: String) throws -> Int32 {
    var database: OpaquePointer?
    guard sqlite3_open(path, &database) == SQLITE_OK else {
        throw CocoaError(.fileReadUnknown)
    }
    defer { sqlite3_close(database) }
    sqlite3_busy_timeout(database, 10000)
    var prepared: OpaquePointer?
    guard sqlite3_prepare_v2(database, statement, -1, &prepared, nil) == SQLITE_OK else {
        throw NSError(domain: "Z8MediaKey", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(database))])
    }
    defer { sqlite3_finalize(prepared) }
    let code = sqlite3_step(prepared)
    if code == SQLITE_ROW {
        return sqlite3_column_int(prepared, 0)
    }
    guard code == SQLITE_DONE else {
        throw NSError(domain: "Z8MediaKey", code: 2, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(database))])
    }
    return -1
}

private func z8KeyManager(_ path: String, _ encryption: ValueBoxEncryptionParameters?) -> AccountManager<TelegramAccountManagerTypes> {
    AccountManager<TelegramAccountManagerTypes>(basePath: path, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}), encryptionParameters: encryption)
}

func observeLinkedZ8MediaKey(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var out: [String: Any] = [:]
    try host.withAccount { account, _ in
        let path = account.basePath + "/z8-media-key"
        let database = path + "/db/db_sqlite"
        let openOnce: (ValueBoxEncryptionParameters?) throws -> Bool = { encryption in
            let manager = z8KeyManager(path, encryption)
            defer { host.drainManager(manager) }
            _ = try host.first(manager.transaction { _ in true })
            return manager.mediaBox.encryptionKeyProvider != nil
        }
        _ = try openOnce(nil)
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        for statement in input["statements"] as! [String] {
            _ = try z8Sql(database, statement)
        }
        let previous = MediaBox.encryptsNewMediaByDefault
        MediaBox.encryptsNewMediaByDefault = true
        defer { MediaBox.encryptsNewMediaByDefault = previous }
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 1, count: 32))!, salt: .init(data: Data(repeating: 2, count: 16))!)
        out["configured"] = try openOnce(encryption)
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        out["storedLength"] = Int(try z8Sql(database, "SELECT coalesce(sum(length(value)), 0) FROM t0 WHERE key = 4"))
    }
    return out
}
#endif
