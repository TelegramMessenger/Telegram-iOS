import Foundation
@testable import Postbox
import sqlcipher
import SwiftSignalKit

func databaseGuard(_ name: String, _ box: Postbox, _ directory: String) {
    let queue = Queue(name: "PostboxConformance.DatabaseGuard")
    queue.sync {
        let root = directory + "/database-guard"
        let path = root + "/db_sqlite"
        func open(_ base: String, readOnly: Bool = false, encrypted: Bool = false) -> SqliteValueBox {
            SqliteValueBox(basePath: base, queue: queue, isTemporary: false, isReadOnly: readOnly,
                useCaches: false, removeDatabaseOnError: true, encryptionParameters: encrypted ? encryption : nil,
                upgradeProgress: { _ in })!
        }
        try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: false)
        switch name {
        case "database_empty_reopen":
            setPostboxLogger({ text in
                if text == "Empty database, setting the encryption key" {
                    let files = FileManager.default
                    try! files.moveItem(atPath: path, toPath: path + ".empty")
                    try! files.createDirectory(atPath: path, withIntermediateDirectories: false)
                    try! Data([7, 9]).write(to: URL(fileURLWithPath: path + "/sentinel"))
                }
            }, sync: {})
            _ = open(root, encrypted: true)
        case "database_moved_encrypted", "database_moved_plain":
            let original = open(root, encrypted: true)
            let table = ValueBoxTable(id: 7, keyType: .binary, compactValuesOnCreation: false)
            original.begin()
            original.set(table, key: key("01"), value: MemoryBuffer(data: Data([1, 2, 3])))
            original.commit()
            original.internalClose()
            let staged = root + "-staged"
            let next = open(staged, encrypted: true)
            next.begin()
            next.set(table, key: key("01"), value: MemoryBuffer(data: Data([4, 5, 6])))
            next.commit()
            next.internalClose()
            let files = FileManager.default
            try! files.copyItem(atPath: path, toPath: root + "-before")
            try! files.copyItem(atPath: staged + "/db_sqlite", toPath: root + "-after")
            let needsKey = name == "database_moved_plain"
            setPostboxLogger({ text in
                if text == (needsKey ? "Encryption key is required" : "Encryption key is invalid") {
                    try! files.moveItem(atPath: root, toPath: root + "-parked")
                    try! files.moveItem(atPath: staged, toPath: root)
                }
            }, sync: {})
            let other = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: true,
                key: .init(data: Data(repeating: 42, count: 32))!, salt: .init(data: Data(repeating: 43, count: 16))!)
            _ = SqliteValueBox(basePath: root, queue: queue, isTemporary: false, isReadOnly: false,
                useCaches: false, removeDatabaseOnError: true, encryptionParameters: needsKey ? nil : other, upgradeProgress: { _ in })
        case "database_rotation_directory", "database_rotation_invalid", "database_rotation_locked":
            let initial = open(root)
            let table = ValueBoxTable(id: 7, keyType: .binary, compactValuesOnCreation: false)
            initial.begin()
            initial.set(table, key: key("01"), value: MemoryBuffer(data: Data([7, 8, 9])))
            initial.commit()
            initial.internalClose()
            var blocker: Database?
            SqliteValueBox.setReencryptionStepObserver(databasePath: path) { phase in
                if phase == .cleanedUp {
                    let files = FileManager.default
                    try! files.moveItem(atPath: path, toPath: path + ".rotated")
                    if name == "database_rotation_directory" {
                        try! files.createDirectory(atPath: path, withIntermediateDirectories: false)
                    } else if name == "database_rotation_invalid" {
                        try! Data(repeating: 0x31, count: 4096).write(to: URL(fileURLWithPath: path))
                    } else {
                        blocker = Database(path, readOnly: false)!
                        precondition(blocker!.execute("PRAGMA journal_mode=DELETE; CREATE TABLE fixture (id INTEGER); BEGIN EXCLUSIVE"))
                    }
                    try! files.copyItem(atPath: path + ".rotated", toPath: path + ".snapshot")
                }
                return true
            }
            defer { SqliteValueBox.setReencryptionStepObserver(databasePath: path, nil) }
            _ = open(root, encrypted: true)
            withExtendedLifetime(blocker) {}
            return
        case "database_parent_file":
            try! Data().write(to: URL(fileURLWithPath: path))
            _ = open(path + "/nested")
            return
        case "database_directory":
            try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
            _ = open(root)
            return
        case "database_missing_key":
            open(root, encrypted: true).internalClose()
            _ = open(root)
            return
        case "database_unavailable":
            let lock = Database(path, readOnly: false)!
            precondition(lock.execute("PRAGMA journal_mode=DELETE; CREATE TABLE fixture (id INTEGER); BEGIN EXCLUSIVE"))
            withExtendedLifetime(lock) { _ = open(root) }
            return
        case "database_readonly_drop":
            open(root).internalClose()
            open(root, readOnly: true).drop()
            return
        default:
            break
        }

        let other = Database(path, readOnly: false)!
        defer { _ = SqliteValueBox.closeConnection(other) }
        func execute(_ query: String) {
            precondition(other.execute(query))
        }
        switch name {
        case "database_corrupt_step", "database_corrupt_try_step":
            execute("CREATE VIRTUAL TABLE ft USING fts5(body); INSERT INTO ft VALUES ('word'); DELETE FROM ft_content")
            precondition(sqlite3_extended_result_codes(other.handle, 0) == SQLITE_OK)
            let check = sqlnextPrepare(other, "INSERT INTO ft(ft) VALUES ('integrity-check')")
            defer { check.destroy() }
            if name == "database_corrupt_step" {
                _ = check.step(handle: other.handle, pathToRemoveOnError: path)
            } else {
                _ = check.tryStep(handle: other.handle, pathToRemoveOnError: path)
            }
            return
        case "database_invalid_key":
            execute("CREATE TABLE t7 (key TEXT, value BLOB)")
        case "database_replace_primary", "database_ignore_primary":
            execute("CREATE TABLE t7 (key BLOB PRIMARY KEY)")
        case "database_replace_index":
            execute("CREATE TABLE t7 (key BLOB)")
        case "database_rollback":
            execute("CREATE TABLE t7 (key BLOB PRIMARY KEY, value BLOB)")
            execute("CREATE TRIGGER reject_write BEFORE INSERT ON t7 BEGIN SELECT RAISE(ROLLBACK, 'fixture rollback'); END")
        default:
            break
        }

        let store = open(root)
        defer { store.internalClose() }
        let table = ValueBoxTable(id: 7, keyType: .binary, compactValuesOnCreation: false)
        let value = MemoryBuffer(data: Data([1]))
        switch name {
        case "database_missing_name", "database_missing_sql":
            let tableName = name == "database_missing_name" ? "NULL" : "'fixture'"
            execute("PRAGMA writable_schema=ON")
            execute("INSERT INTO sqlite_master (type, name, tbl_name, rootpage, sql) VALUES ('table', \(tableName), 'fixture', 0, NULL)")
            execute("PRAGMA writable_schema=OFF")
            store.reloadTables()
        case "database_busy":
            execute("BEGIN IMMEDIATE")
            store.begin()
        case "database_rollback", "database_replace_primary", "database_replace_index":
            store.begin()
            store.set(table, key: key("01"), value: value)
        case "database_ignore_primary":
            store.setOrIgnore(table, key: key("01"), value: value)
        case "database_missing_fts", "database_null_fts_id":
            execute("INSERT INTO __meta_fulltext_tables VALUES (7)")
            if name == "database_null_fts_id" {
                execute("CREATE VIRTUAL TABLE ft7 USING fts5(collectionId, itemId, contents, tags)")
                execute("INSERT INTO ft7 VALUES ('group', NULL, 'word', '')")
            }
            store.reloadTables()
            store.fullTextMatch(ValueBoxFullTextTable(id: 7), collectionId: nil, query: "word", tags: nil) { _, _ in true }
        default:
            fatalError("unknown database guard")
        }
    }
}
