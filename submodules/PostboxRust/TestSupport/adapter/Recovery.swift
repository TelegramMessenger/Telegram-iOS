import Foundation
@testable import Postbox
import SwiftSignalKit

private let recoveryQueue = Queue(name: "PostboxConformance.Recovery")
private let recoveryTable = ValueBoxTable(id: 1000, keyType: .binary, compactValuesOnCreation: false)
private let recoveryFileSuffixes = ["", "-wal", "-shm", "-open-failures", "-guard", "-neighbor"]

private func recoveryParameters(_ configuration: Any) -> ValueBoxEncryptionParameters? {
    guard let values = configuration as? [Any] else { return nil }
    func credential(_ seed: Int) -> ValueBoxEncryptionParameters.Previous {
        let value = UInt8(seed)
        return .init(key: .init(data: Data(repeating: value, count: 32))!,
                     salt: .init(data: Data(repeating: value &+ 1, count: 16))!)
    }
    let current = credential(values[0] as! Int)
    let previous = (values[1] as? Int).map(credential)
    return .init(forceEncryptionIfNoSet: values[2] as! Bool, key: current.key, salt: current.salt, previous: previous)
}

private func recoveryState(_ state: ValueBoxDatabaseKeyState) -> [Any] {
    switch state {
    case .missing: return ["missing"]
    case .plaintext: return ["plaintext"]
    case .current: return ["current"]
    case .previous: return ["previous"]
    case .unreadable: return ["unreadable"]
    case let .unavailable(code): return ["unavailable", code]
    }
}

private func recoveryResult(_ result: ValueBoxDatabaseMigrationResult) -> [Any] {
    switch result {
    case .missing: return ["missing"]
    case .alreadyCurrent: return ["alreadyCurrent"]
    case .plaintextKept: return ["plaintextKept"]
    case let .migrated(from): return ["migrated", recoveryState(from)]
    case .unreadable: return ["unreadable"]
    case let .unavailable(code): return ["unavailable", code]
    case let .failed(from, reason): return ["failed", recoveryState(from), reason]
    }
}

private func recoveryMode(_ mode: String) -> (temporary: Bool, readOnly: Bool, owner: Bool) {
    switch mode {
    case "owner": return (false, false, true)
    case "nonOwner": return (false, false, false)
    case "temporary": return (true, false, true)
    case "reader": return (true, true, true)
    default: fatalError("unknown recovery connection mode")
    }
}

private func recoveryOpen(_ path: String, mode: String, parameters: ValueBoxEncryptionParameters?, progress: (Float) -> Void) -> SqliteValueBox? {
    let mode = recoveryMode(mode)
    return SqliteValueBox(basePath: path, queue: recoveryQueue, isTemporary: mode.temporary,
                          isReadOnly: mode.readOnly, useCaches: false, removeDatabaseOnError: mode.owner,
                          encryptionParameters: parameters, upgradeProgress: progress)
}

private func recoveryOpenAction(_ action: [Any], path: String) -> [Any] {
    let database = path + "/db_sqlite"
    let stop = action[3] as? String
    let freeSpace = (action[4] as? NSNumber)?.int64Value
    var phases: [String] = []
    SqliteValueBox.setReencryptionStepObserver(databasePath: database) { phase in
        phases.append(phase.rawValue)
        return phase.rawValue != stop
    }
    if let freeSpace = freeSpace {
        SqliteValueBox.setReencryptionFreeSpaceProvider(databasePath: database, { freeSpace })
    }
    defer {
        SqliteValueBox.setReencryptionStepObserver(databasePath: database, nil)
        SqliteValueBox.setReencryptionFreeSpaceProvider(databasePath: database, nil)
    }
    var progress: [Float] = []
    let store = recoveryOpen(path, mode: action[2] as! String, parameters: recoveryParameters(action[1]), progress: { progress.append($0) })
    guard let store = store else { return [false, progress, phases, [] as [[String]]] }
    defer { store.internalClose() }
    store.begin()
    for row in action[5] as! [[String]] {
        store.set(recoveryTable, key: key(row[0]), value: MemoryBuffer(data: bytes(row[1])))
    }
    var rows: [[String]] = []
    store.scan(recoveryTable, values: { key, value in
        rows.append([key.description, hex(value.makeData())])
        return true
    })
    store.commit()
    return [true, progress, phases, rows]
}

private func recoveryFailedExport(_ path: String, parameters: ValueBoxEncryptionParameters) -> [Any] {
    let source = path + "/db_sqlite"
    let exported = SqliteValueBox.reencryptionDirectoryPath(databasePath: source) + "/db_sqlite"
    let exportKey = SqliteValueBox.cipherHexKey(key: parameters.key, salt: parameters.salt)
    var edit: [Bool] = []
    SqliteValueBox.setReencryptionStepObserver(databasePath: source) { phase in
        if phase == .exported {
            if case let .success(copy) = SqliteValueBox.openCipherConnection(path: exported, readOnly: false, hexKey: exportKey) {
                edit = [copy.execute("DELETE FROM t1000 WHERE key = x'01'"), SqliteValueBox.closeConnection(copy)]
            } else {
                edit = [false, false]
            }
        }
        return true
    }
    defer { SqliteValueBox.setReencryptionStepObserver(databasePath: source, nil) }
    let result = SqliteValueBox.migrateDatabaseEncryption(basePath: path, encryptionParameters: parameters)
    return [edit, recoveryResult(result)]
}

private func recoveryBusy(_ path: String) -> [Bool] {
    let holder = Database(path + "/db_sqlite", readOnly: false)!
    let mode = holder.execute("PRAGMA locking_mode=EXCLUSIVE")
    let begin = holder.execute("BEGIN IMMEDIATE")
    let change = holder.execute("CREATE TABLE lock_fixture (v INTEGER)")
    let store = recoveryOpen(path, mode: "temporary", parameters: nil, progress: { _ in })
    let opened = store != nil
    store?.internalClose()
    return [mode, begin, change, opened, holder.execute("ROLLBACK")]
}

private func recoveryStaleHandle(_ path: String) -> [Bool] {
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    let source = path + "/db_sqlite"
    let replacement = path + "/replacement"
    let original = Database(source, readOnly: false)!
    let next = Database(replacement, readOnly: false)!
    let originalCreated = original.execute("CREATE TABLE original (v INTEGER)")
    let replacementCreated = next.execute("CREATE TABLE replacement (v INTEGER)")
    let replacementClosed = SqliteValueBox.closeConnection(next)
    let stale = Database(source, readOnly: false)!
    let wasMoved = SqliteValueBox.hasMoved(stale)
    let originalClosed = SqliteValueBox.closeConnection(original)
    let installed = rename(replacement, source) == 0
    let isMoved = SqliteValueBox.hasMoved(stale)
    return [originalCreated, replacementCreated, replacementClosed, wasMoved,
            originalClosed, installed, isMoved, SqliteValueBox.closeConnection(stale)]
}

private func recoveryLock(_ path: String) -> [Bool] {
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    let database = path + "/db_sqlite"
    let holder = SqliteValueBoxOwnerLock.acquire(databasePath: database, timeout: 0)
    let blocked = SqliteValueBoxOwnerLock.acquire(databasePath: database, timeout: 0)
    blocked?.release()
    holder?.release()
    let next = SqliteValueBoxOwnerLock.acquire(databasePath: database, timeout: 0)
    next?.release()
    return [holder != nil, blocked != nil, next != nil]
}

private func recoveryAction(_ action: [Any], path: String) -> Any {
    let database = path + "/db_sqlite"
    switch action[0] as! String {
    case "rotationSnapshots":
        return rotationSnapshots(path, action)
    case "reopenSnapshot":
        let phase = SqliteValueBoxReencryptionStep(rawValue: action[2] as! String)!
        let snapshot = path + "-" + phase.rawValue
        let credentials = recoveryParameters(action[1])!
        let state = recoveryState(SqliteValueBox.probeDatabaseKeyState(basePath: snapshot, encryptionParameters: credentials))
        let reopened = recoveryOpen(snapshot, mode: "owner", parameters: credentials, progress: { _ in })!
        let records = rotationRows(reopened, count: action[3] as! Int)
        reopened.internalClose()
        return [state, records, recoveryState(SqliteValueBox.probeDatabaseKeyState(basePath: snapshot, encryptionParameters: credentials)),
            FileManager.default.fileExists(atPath: SqliteValueBox.reencryptionDirectoryPath(databasePath: snapshot + "/db_sqlite"))] as [Any]
    case "classify":
        let code = (action[1] as! NSNumber).int32Value
        return [SqliteValueBox.isKeyMismatchCode(code), SqliteValueBox.isTransientResultCode(code), isLockContentionSqliteResultCode(code)]
    case "errnoPolicy":
        let codes = [EPERM, EACCES, EMFILE, ENFILE, ENOMEM, ENOSPC, EAGAIN, EINTR, EIO, EISDIR, 0]
        return codes.map(shouldCountOpenFailure)
    case "open": return recoveryOpenAction(action, path: path)
    case "state":
        return recoveryState(SqliteValueBox.probeDatabaseKeyState(basePath: path, encryptionParameters: recoveryParameters(action[1])!))
    case "keyCodes":
        let probe = SqliteValueBox.probeDatabaseKeyCodes(basePath: path, encryptionParameters: recoveryParameters(action[1])!)
        let codes = [probe.plaintextCode, probe.currentKeyCode, probe.previousKeyCode].map { $0.map { $0 as Any } ?? NSNull() }
        return [recoveryState(probe.state), codes] as [Any]
    case "migrate":
        return recoveryResult(SqliteValueBox.migrateDatabaseEncryption(basePath: path, encryptionParameters: recoveryParameters(action[1])!))
    case "lateWal":
        SqliteValueBox.setReencryptionStepObserver(databasePath: database) { phase in
            if phase == .verified {
                try! Data([0x57]).write(to: URL(fileURLWithPath: database + "-wal"))
            }
            return true
        }
        defer { SqliteValueBox.setReencryptionStepObserver(databasePath: database, nil) }
        return recoveryResult(SqliteValueBox.migrateDatabaseEncryption(basePath: path, encryptionParameters: recoveryParameters(action[1])!))
    case "restoredSource":
        let url = URL(fileURLWithPath: database)
        let snapshot = try! Data(contentsOf: url)
        var restored = false
        SqliteValueBox.setReencryptionStepObserver(databasePath: database) { phase in
            if phase == .cleanedUp {
                try! snapshot.write(to: url, options: .atomic)
                restored = true
            }
            return true
        }
        defer { SqliteValueBox.setReencryptionStepObserver(databasePath: database, nil) }
        let store = recoveryOpen(path, mode: "owner", parameters: recoveryParameters(action[1]), progress: { _ in })
        defer { store?.internalClose() }
        store?.begin()
        let value = store?.get(recoveryTable, key: key("01"))?.makeData()
        store?.commit()
        return [restored, value.map(hex) as Any] as [Any]
    case "incompleteExport": return recoveryFailedExport(path, parameters: recoveryParameters(action[1])!)
    case "exportExists":
        return FileManager.default.fileExists(atPath: SqliteValueBox.reencryptionDirectoryPath(databasePath: database))
    case "seedSides":
        try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        for suffix in recoveryFileSuffixes {
            try! Data("2".utf8).write(to: URL(fileURLWithPath: database + suffix))
        }
        return SqliteValueBox.consecutiveOpenFailures(databasePath: database)
    case "clearFiles":
        SqliteValueBox.removeDatabaseFiles(databasePath: database)
        return recoveryFileSuffixes.map { FileManager.default.fileExists(atPath: database + $0) }
    case "walOnly":
        try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try! Data().write(to: URL(fileURLWithPath: database))
        try! Data([0x57]).write(to: URL(fileURLWithPath: database + "-wal"))
        return SqliteValueBox.isEmptyDatabaseFile(databasePath: database)
    case "busy": return recoveryBusy(path)
    case "stale": return recoveryStaleHandle(path)
    case "lock": return recoveryLock(path)
    case "rollbackMode":
        let store = Database(database, readOnly: false)!
        return [store.execute("PRAGMA journal_mode=DELETE"), SqliteValueBox.closeConnection(store)]
    default: fatalError("unknown ValueBox recovery action")
    }
}

func recoveryProbe(_ op: [Any]) -> [Any] {
    let name = op[1] as! String
    precondition(!name.isEmpty && name.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 })
    let path = directory + "/recovery/" + name
    var reads: [Any] = []
    recoveryQueue.sync {
        reads = op.dropFirst(2).map { recoveryAction($0 as! [Any], path: path) }
    }
    return reads
}

private let rotationTable = ValueBoxTable(id: 1000, keyType: .int64, compactValuesOnCreation: false)
private let rotationSearch = ValueBoxFullTextTable(id: 2000)

private func rotationKey(_ number: Int) -> ValueBoxKey {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: Int64(number))
    return key
}

private func rotationRows(_ store: SqliteValueBox, count: Int) -> [Any] {
    store.begin()
    let values = (1...count).map { number in
        store.get(rotationTable, key: rotationKey(number)).map { hex($0.makeData()) }
    }
    var matches: [String] = []
    store.fullTextMatch(rotationSearch, collectionId: "c", query: "rotation", tags: nil) { _, item in
        matches.append(item)
        return true
    }
    store.commit()
    return [values, matches]
}

private func rotationSnapshots(_ path: String, _ action: [Any]) -> [Any] {
    let files = FileManager.default
    let unclean = action[3] as! Bool
    let rows = action[4] as! [String]
    let writer = recoveryOpen(path, mode: "owner", parameters: recoveryParameters(action[1]), progress: { _ in })!
    writer.begin()
    for (index, row) in rows.enumerated() {
        writer.set(rotationTable, key: rotationKey(index + 1), value: MemoryBuffer(data: bytes(row)))
    }
    writer.fullTextSet(rotationSearch, collectionId: "c", itemId: "item1", contents: "rotation keeps search 1", tags: "")
    writer.commit()
    if unclean {
        try! files.copyItem(atPath: path, toPath: path + "-live")
    }
    writer.internalClose()
    if unclean {
        try! files.moveItem(atPath: path, toPath: path + "-closed")
        try! files.moveItem(atPath: path + "-live", toPath: path)
    }
    let database = path + "/db_sqlite"
    let walSize = (try? files.attributesOfItem(atPath: database + "-wal")[.size] as? NSNumber)?.intValue ?? 0
    var phases: [String] = []
    SqliteValueBox.setReencryptionStepObserver(databasePath: database) { phase in
        phases.append(phase.rawValue)
        try! files.copyItem(atPath: path, toPath: path + "-" + phase.rawValue)
        return true
    }
    defer { SqliteValueBox.setReencryptionStepObserver(databasePath: database, nil) }
    let migrated = recoveryOpen(path, mode: "owner", parameters: recoveryParameters(action[2]), progress: { _ in })!
    defer { migrated.internalClose() }
    return [walSize > 0, phases, rotationRows(migrated, count: rows.count)]
}
