import Foundation
@testable import Postbox
import SwiftSignalKit

private let storeGapsQueue = Queue(name: "PostboxConformance.StoreGaps")
private let storeGapsTable = ValueBoxTable(id: 1000, keyType: .binary, compactValuesOnCreation: false)

private func storeGapsParameters(_ value: Int) -> ValueBoxEncryptionParameters {
    func credential(_ number: UInt8) -> ValueBoxEncryptionParameters.Previous {
        .init(key: .init(data: Data(repeating: number, count: 32))!,
              salt: .init(data: Data(repeating: number &+ 1, count: 16))!)
    }
    let current = credential(value == 1 ? 17 : 34)
    return .init(forceEncryptionIfNoSet: true, key: current.key, salt: current.salt, previous: value == 3 ? credential(17) : nil)
}

private func storeGapsOpen(_ path: String, owner: Bool, parameters: ValueBoxEncryptionParameters?, inMemory: Bool = false) -> SqliteValueBox {
    SqliteValueBox(basePath: path, queue: storeGapsQueue, isTemporary: !owner, isReadOnly: false,
                   useCaches: false, removeDatabaseOnError: owner, encryptionParameters: parameters,
                   upgradeProgress: { _ in }, inMemory: inMemory)!
}

private func storeGapsWrite(_ rows: [[String]], to store: SqliteValueBox) {
    for row in rows {
        store.set(storeGapsTable, key: key(row[0]), value: MemoryBuffer(data: bytes(row[1])))
    }
}

private func storeGapsRows(_ store: SqliteValueBox) -> [[String]] {
    var rows: [[String]] = []
    store.scan(storeGapsTable, values: { key, value in
        rows.append([key.description, hex(value.makeData())])
        return true
    })
    return rows
}

private func storeGapsState(_ state: ValueBoxDatabaseKeyState) -> String {
    switch state {
    case .missing: return "missing"
    case .plaintext: return "plaintext"
    case .current: return "current"
    case .previous: return "previous"
    case .unreadable: return "unreadable"
    case .unavailable: return "unavailable"
    }
}

private func storeGapsMigrate(_ path: String, parameters: ValueBoxEncryptionParameters) -> [String] {
    switch SqliteValueBox.migrateDatabaseEncryption(basePath: path, encryptionParameters: parameters) {
    case .missing: return ["missing"]
    case .alreadyCurrent: return ["alreadyCurrent"]
    case .plaintextKept: return ["plaintextKept"]
    case let .migrated(from): return ["migrated", storeGapsState(from)]
    case .unreadable: return ["unreadable"]
    case let .unavailable(code): return ["unavailable", String(code)]
    case let .failed(from, reason): return ["failed", storeGapsState(from), reason]
    }
}

private func storeGapsFilesystemFault(_ action: String, path: String) -> [Any] {
    let database = path + "/db_sqlite"
    let stage = SqliteValueBox.reencryptionDirectoryPath(databasePath: database)
    let copy = stage + "/db_sqlite"
    var applied = false
    SqliteValueBox.setReencryptionStepObserver(databasePath: database) { phase in
        do {
            switch (action, phase) {
            case ("stage-file", .exclusive):
                try Data("stage barrier".utf8).write(to: URL(fileURLWithPath: stage))
            case ("attach-directory", .exportPrepared):
                try FileManager.default.createDirectory(atPath: copy, withIntermediateDirectories: false)
            case ("reopen-directory", .exported):
                try FileManager.default.removeItem(atPath: copy)
                try FileManager.default.createDirectory(atPath: copy, withIntermediateDirectories: false)
            case ("cold-journal", .verified):
                try Data([0]).write(to: URL(fileURLWithPath: database + "-journal"))
            case ("inaccessible-journal", .verified):
                try Data().write(to: URL(fileURLWithPath: database + "-journal"))
                precondition(chmod(database + "-journal", 0) == 0)
            case ("active-journal", .verified):
                try Data([1]).write(to: URL(fileURLWithPath: database + "-journal"))
            case ("rename-missing-export", .sourceSidecarsRemoved):
                try FileManager.default.removeItem(atPath: copy)
            default: return true
            }
            applied = true
        } catch {
            applied = false
        }
        return true
    }
    defer {
        SqliteValueBox.setReencryptionStepObserver(databasePath: database, nil)
        if action == "active-journal" || action == "inaccessible-journal" {
            try? FileManager.default.removeItem(atPath: database + "-journal")
        }
    }
    let outcome = storeGapsMigrate(path, parameters: storeGapsParameters(3))
    return [applied, outcome, FileManager.default.fileExists(atPath: stage)]
}

private func storeGapsWAL(_ path: String, parameterID: Int, writes: [[String]]) -> [Any] {
    let parameters = parameterID == 0 ? nil : storeGapsParameters(parameterID)
    let database = path + "/db_sqlite"
    let store = storeGapsOpen(path, owner: true, parameters: parameters)
    defer { store.internalClose() }
    store.begin()
    storeGapsWrite(writes, to: store)
    store.commit()
    let hasWAL = (SqliteValueBox.fileLength(database + "-wal") ?? 0) > 0
    let code = SqliteValueBox.probeWalAwareCode(databasePath: database, hexKey: parameters.map {
        SqliteValueBox.cipherHexKey(key: $0.key, salt: $0.salt)
    })
    return [hasWAL, code, storeGapsRows(store)]
}

private func storeGapsAbsent(_ path: String) -> [Any] {
    let database = path + "/absent/db_sqlite"
    let lock = SqliteValueBoxOwnerLock.acquire(databasePath: database, timeout: 0)
    defer { lock?.release() }
    let openCode: Int32?
    switch SqliteValueBox.openCipherConnection(path: database, readOnly: true, hexKey: nil) {
    case let .success(connection):
        _ = SqliteValueBox.closeConnection(connection)
        openCode = nil
    case let .failure(error): openCode = error.code
    }
    let key = storeGapsParameters(1)
    let keyCode = SqliteValueBox.probeKeyCode(databasePath: database, hexKey: SqliteValueBox.cipherHexKey(key: key.key, salt: key.salt))
    return [lock != nil, openCode.map { $0 as Any } ?? NSNull(), keyCode,
            SqliteValueBox.probeWalAwareCode(databasePath: database, hexKey: nil)]
}

private func storeGapsLegacy(_ path: String) -> [Any] {
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    let database = Database(path + "/db_sqlite", readOnly: false)!
    let setup = [
        database.execute("CREATE TABLE t1000 (key BLOB, value BLOB)"),
        database.execute("CREATE UNIQUE INDEX fixture_legacy_key ON t1000 (key)"),
        database.execute("INSERT INTO t1000 VALUES (x'00', x'1234'), (x'01', x'abcd')"),
        SqliteValueBox.closeConnection(database), SqliteValueBox.closeConnection(database)
    ]
    let store = storeGapsOpen(path, owner: false, parameters: nil)
    defer { store.internalClose() }
    store.begin()
    store.setOrIgnore(storeGapsTable, key: key("00"), value: MemoryBuffer(data: bytes("1234")))
    store.copy(fromTable: storeGapsTable, fromKey: key("00"), toTable: storeGapsTable, toKey: key("01"))
    storeGapsWrite([["02", "ff"]], to: store)
    store.commit()
    return [setup, storeGapsRows(store)]
}

private func storeGapsAction(_ action: [Any], path: String) -> Any {
    let database = path + "/db_sqlite"
    let stage = SqliteValueBox.reencryptionDirectoryPath(databasePath: database)
    switch action[0] as! String {
    case "open":
        let mode = action[1] as! String
        let parameterID = action[2] as! Int
        let parameters = parameterID == 0 ? nil : storeGapsParameters(parameterID)
        let store = storeGapsOpen(path, owner: mode != "nonowner", parameters: parameters, inMemory: mode == "memory")
        defer { store.internalClose() }
        let before = storeGapsRows(store)
        store.begin()
        storeGapsWrite(action[3] as! [[String]], to: store)
        store.commit()
        return [before, storeGapsRows(store)]
    case "stage":
        try! FileManager.default.createDirectory(atPath: stage, withIntermediateDirectories: true)
        let marker = URL(fileURLWithPath: stage + "/sentinel")
        try! Data("interrupted export".utf8).write(to: marker)
        return FileManager.default.fileExists(atPath: marker.path)
    case "hasStage":
        return FileManager.default.fileExists(atPath: stage)
    case "hasDatabase":
        return FileManager.default.fileExists(atPath: database)
    case "fault":
        return storeGapsFilesystemFault(action[1] as! String, path: path)
    case "migrate":
        return storeGapsMigrate(path, parameters: storeGapsParameters(action[1] as! Int))
    case "state":
        return storeGapsState(SqliteValueBox.probeDatabaseKeyState(basePath: path, encryptionParameters: storeGapsParameters(action[1] as! Int)))
    case "wal":
        return storeGapsWAL(path, parameterID: action[1] as! Int, writes: action[2] as! [[String]])
    case "legacy":
        return storeGapsLegacy(path)
    case "absent":
        return storeGapsAbsent(path)
    default: fatalError("unknown ValueBox gap probe")
    }
}

func storegapsProbe(_ op: [Any]) -> [Any] {
    let name = op[1] as! String
    precondition(!name.isEmpty && name.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 })
    let path = directory + "/store-gaps/" + name
    var results: [Any] = []
    storeGapsQueue.sync {
        results = op.dropFirst(2).map { storeGapsAction($0 as! [Any], path: path) }
    }
    return results
}
