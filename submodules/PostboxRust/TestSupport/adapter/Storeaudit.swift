import Foundation
@testable import Postbox
import SwiftSignalKit

private let storeAuditQueue = Queue(name: "PostboxConformance.StoreAudit")
private let storeAuditTable = ValueBoxTable(id: 1000, keyType: .binary, compactValuesOnCreation: false)

private func storeAuditCredentials(_ current: UInt8, previous: UInt8? = nil) -> ValueBoxEncryptionParameters {
    func material(_ seed: UInt8) -> ValueBoxEncryptionParameters.Previous {
        .init(key: .init(data: Data(repeating: seed, count: 32))!,
              salt: .init(data: Data(repeating: seed &+ 1, count: 16))!)
    }
    let current = material(current)
    return .init(forceEncryptionIfNoSet: true, key: current.key, salt: current.salt, previous: previous.map(material))
}

private func storeAuditOpen(_ path: String, parameters: ValueBoxEncryptionParameters?, owner: Bool, readOnly: Bool = false) -> SqliteValueBox? {
    SqliteValueBox(basePath: path, queue: storeAuditQueue, isTemporary: !owner, isReadOnly: readOnly,
                   useCaches: false, removeDatabaseOnError: owner, encryptionParameters: parameters, upgradeProgress: { _ in })
}

private func storeAuditRead(_ store: SqliteValueBox) -> [String] {
    var rows: [String] = []
    store.scan(storeAuditTable, values: { _, value in
        rows.append(hex(value.makeData()))
        return true
    })
    return rows
}

private func storeAuditPut(_ store: SqliteValueBox, key name: String, value: String) {
    store.begin()
    store.set(storeAuditTable, key: key(name), value: MemoryBuffer(data: bytes(value)))
    store.commit()
}

private func storeAuditMigration(_ path: String, parameters: ValueBoxEncryptionParameters) -> [String] {
    switch SqliteValueBox.migrateDatabaseEncryption(basePath: path, encryptionParameters: parameters) {
    case .missing: return ["missing"]
    case .alreadyCurrent: return ["alreadyCurrent"]
    case .plaintextKept: return ["plaintextKept"]
    case let .migrated(state): return ["migrated", storeAuditState(state)]
    case .unreadable: return ["unreadable"]
    case let .unavailable(code): return ["unavailable", String(code)]
    case let .failed(state, reason): return ["failed", storeAuditState(state), reason]
    }
}

private func storeAuditState(_ state: ValueBoxDatabaseKeyState) -> String {
    switch state {
    case .missing: return "missing"
    case .plaintext: return "plaintext"
    case .current: return "current"
    case .previous: return "previous"
    case .unreadable: return "unreadable"
    case .unavailable: return "unavailable"
    }
}

private func storeAuditContention(_ path: String, snapshot: Bool) -> [Any] {
    let old = storeAuditCredentials(17)
    let rotated = storeAuditCredentials(34, previous: 17)
    let seed = storeAuditOpen(path, parameters: old, owner: true)!
    storeAuditPut(seed, key: "01", value: "aa")
    seed.internalClose()

    let reader = storeAuditOpen(path, parameters: old, owner: false, readOnly: true)!
    reader.begin()
    let before = storeAuditRead(reader)
    if snapshot {
        let writer = storeAuditOpen(path, parameters: old, owner: false)!
        storeAuditPut(writer, key: "02", value: "bb")
        writer.internalClose()
    } else {
        reader.commit()
    }

    let blocked = storeAuditMigration(path, parameters: rotated)
    let held = storeAuditRead(reader)
    if snapshot {
        reader.commit()
    }
    reader.internalClose()

    let recovered = storeAuditMigration(path, parameters: rotated)
    let final = storeAuditOpen(path, parameters: rotated, owner: false, readOnly: true)!
    defer { final.internalClose() }
    return [before, blocked, held, recovered, storeAuditRead(final)]
}

private func storeAuditProbeFiles(_ path: String) -> [Any] {
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    let absent = path + "/absent"
    let folder = path + "/folder"
    try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false)
    let empty = path + "/empty"
    let emptyStore = Database(empty, readOnly: false)!
    let emptyClosed = SqliteValueBox.closeConnection(emptyStore)
    let wide = path + "/wide"
    let wideStore = Database(wide, readOnly: false)!
    let widePrepared = wideStore.execute("PRAGMA page_size=8192")
    let wideWritten = wideStore.execute("CREATE TABLE fixture (v INTEGER)")
    let wideClosed = SqliteValueBox.closeConnection(wideStore)
    let known = storeAuditCredentials(17)
    let knownKey = SqliteValueBox.cipherHexKey(key: known.key, salt: known.salt)
    let blocked = path + "/blocked"
    try! FileManager.default.createDirectory(atPath: blocked + "/db_sqlite", withIntermediateDirectories: true)
    try! FileManager.default.createDirectory(atPath: blocked + "/db_sqlite-wal", withIntermediateDirectories: true)
    let readOnly = storeAuditOpen(blocked, parameters: nil, owner: false, readOnly: true)
    defer { readOnly?.internalClose() }
    return [
        SqliteValueBox.probeMainFileCode(databasePath: absent, hexKey: nil),
        emptyClosed, widePrepared, wideWritten, wideClosed,
        SqliteValueBox.probePageOneCode(databasePath: folder, hexKey: knownKey),
        SqliteValueBox.probePageOneCode(databasePath: empty, hexKey: knownKey),
        SqliteValueBox.probePageOneCode(databasePath: wide, hexKey: knownKey),
        SqliteValueBox.probeMainFileCode(databasePath: wide, hexKey: nil),
        SqliteValueBox.reencryptionSpaceShortfall(databasePath: path + "/missing-parent/db_sqlite") == nil,
        readOnly != nil
    ]
}

func storeauditProbe(_ op: [Any]) -> [Any] {
    let probe = op[1] as! String
    if probe == "strictBusy" { databaseGuard("database_busy", box, directory); return [] }
    let path = directory + "/store-audit/" + (probe == "contention" ? ((op[2] as! Bool) ? "snapshot" : "idle") : probe)
    var result: [Any] = []
    storeAuditQueue.sync {
        switch probe {
        case "delayed", "owner-timeout", "migration-timeout":
            let parameters = storeAuditCredentials(81)
            let initial = storeAuditOpen(path, parameters: parameters, owner: true)!
            storeAuditPut(initial, key: "01", value: "a1")
            initial.internalClose()
            let lock = SqliteValueBoxOwnerLock.acquire(databasePath: path + "/db_sqlite", timeout: 0)!
            let start = ProcessInfo.processInfo.systemUptime
            if probe == "delayed" {
                DispatchQueue.global().asyncAfter(deadline: .now() + 5.5) { lock.release() }
            }
            if probe == "migration-timeout" {
                result.append(storeAuditMigration(path, parameters: parameters))
                lock.release()
            }
            let opened = storeAuditOpen(path, parameters: parameters, owner: true)!
            if probe == "owner-timeout" { lock.release() }
            defer { opened.internalClose() }
            result.append(ProcessInfo.processInfo.systemUptime - start >= (probe == "delayed" ? 5.0 : 299.0))
            result.append(storeAuditRead(opened))
        case "replacement", "current-missing", "previous-missing":
            result = storeAuditReplacement(path, mode: probe)
        case "schema-lock":
            try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            let file = path + "/probe.sqlite"
            let writer = Database(file, readOnly: false)!
            precondition(writer.execute("PRAGMA journal_mode=DELETE"))
            precondition(writer.execute("CREATE TABLE items (id INTEGER PRIMARY KEY)"))
            let reader = Database(file, readOnly: true)!
            precondition(writer.execute("BEGIN EXCLUSIVE"))
            result.append(SqliteValueBox.probeSchemaCode(reader))
            result.append(SqliteValueBox.probeSchema(reader) == .unavailable(5))
            precondition(writer.execute("ROLLBACK"))
            result.append(SqliteValueBox.probeSchema(reader) == .readable)
            result.append(SqliteValueBox.closeConnection(reader))
            result.append(SqliteValueBox.closeConnection(reader))
            result.append(SqliteValueBox.closeConnection(writer))
        case "strict":
            let store = storeAuditOpen(path, parameters: nil, owner: true)!
            defer { store.internalClose() }
            precondition(ProcessInfo.processInfo.environment["POSTBOX_PROBE_STRICT_TRANSACTIONS"] == "1")
            storeAuditPut(store, key: "01", value: "0042")
            result.append(storeAuditRead(store))
        case "alternate":
            let old = storeAuditCredentials(17)
            let unavailable = storeAuditCredentials(34, previous: 51)
            let owner = storeAuditOpen(path, parameters: old, owner: true)!
            storeAuditPut(owner, key: "01", value: "abcdef")
            owner.internalClose()
            let reader = storeAuditOpen(path, parameters: unavailable, owner: false, readOnly: true)
            result.append(reader != nil)
            reader?.internalClose()
            let renewed = storeAuditOpen(path, parameters: old, owner: false, readOnly: true)!
            defer { renewed.internalClose() }
            result.append(storeAuditRead(renewed))
        case "contention":
            result = storeAuditContention(path, snapshot: op[2] as! Bool)
        case "probes":
            result = storeAuditProbeFiles(path)
        default: fatalError("unknown audited storage probe")
        }
    }
    return result
}

private func storeAuditReplacement(_ path: String, mode: String) -> [Any] {
    let original = storeAuditCredentials(11)
    let current = storeAuditCredentials(22, previous: mode == "previous-missing" ? 11 : nil)
    let parked = path + "-original"
    let staged = path + "-staged"
    func seedStore(_ base: String, _ parameters: ValueBoxEncryptionParameters, _ value: String) {
        let store = storeAuditOpen(base, parameters: parameters, owner: true)!
        storeAuditPut(store, key: "01", value: value)
        store.internalClose()
    }
    func readStore(_ base: String, _ parameters: ValueBoxEncryptionParameters) -> Any {
        guard let store = storeAuditOpen(base, parameters: parameters, owner: false, readOnly: true) else { return NSNull() }
        defer { store.internalClose() }
        return storeAuditRead(store)
    }
    seedStore(path, original, "1100")
    if mode == "replacement" { seedStore(staged, current, "22ff") }
    var moved = false
    var unavailable = false
    var reopened = false
    let result: Any
    do {
        setPostboxLogger({ line in
            if line == "Encryption key is invalid" && !moved {
                moved = true
                try! FileManager.default.moveItem(atPath: path, toPath: parked)
                if mode == "replacement" {
                    try! FileManager.default.moveItem(atPath: staged, toPath: path)
                }
            }
            if line.hasPrefix("Database unavailable (sqlite result 14)") { unavailable = true }
            if line.hasPrefix("Database was replaced while opening, it opens") { reopened = true }
        }, sync: {})
        defer { setPostboxLogger({ _ in }, sync: {}) }
        result = readStore(path, current)
    }
    let remains = FileManager.default.fileExists(atPath: path + "/db_sqlite")
    let oldRows = readStore(parked, original)
    if mode != "replacement" {
        try! FileManager.default.moveItem(atPath: parked, toPath: path)
    }
    return [moved, reopened, unavailable, result, remains, oldRows, readStore(path, mode == "replacement" ? current : original)]
}
