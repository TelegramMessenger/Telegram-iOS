import Foundation
@testable import Postbox
import SwiftSignalKit

private let queriesQueue = Queue(name: "PostboxConformance.Queries")
private let queriesFTS = ValueBoxFullTextTable(id: 90)
private let queriesLateFTS = ValueBoxFullTextTable(id: 91)
private let queriesExportKey = ValueBoxEncryptionParameters(
    forceEncryptionIfNoSet: false,
    key: .init(data: Data(repeating: 57, count: 32))!,
    salt: .init(data: Data(repeating: 58, count: 16))!
)

private func queriesTable(_ layout: Any) -> ValueBoxTable {
    switch layout as! String {
    case "binary": return ValueBoxTable(id: 1, keyType: .binary, compactValuesOnCreation: false)
    case "int64": return ValueBoxTable(id: 2, keyType: .int64, compactValuesOnCreation: false)
    case "late": return ValueBoxTable(id: 3, keyType: .binary, compactValuesOnCreation: true)
    case "compact": return ValueBoxTable(id: 4, keyType: .binary, compactValuesOnCreation: true)
    case "legacy": return ValueBoxTable(id: 5, keyType: .binary, compactValuesOnCreation: false)
    default: fatalError("unknown query ValueBox table")
    }
}

private func queriesKey(_ input: Any, table: ValueBoxTable) -> ValueBoxKey {
    let value = input as! String
    switch table.keyType {
    case .binary: return key(value)
    case .int64:
        let result = ValueBoxKey(length: 8)
        result.setInt64(0, value: Int64(value)!)
        return result
    }
}

private func queriesOpen(_ path: String, readOnly: Bool = false, credentials: ValueBoxEncryptionParameters? = nil) -> SqliteValueBox? {
    SqliteValueBox(basePath: path, queue: queriesQueue, isTemporary: true, isReadOnly: readOnly,
                   useCaches: true, removeDatabaseOnError: false, encryptionParameters: credentials, upgradeProgress: { _ in })
}

private func queriesSeedLegacy(_ path: String) -> [Bool] {
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    let database = Database(path + "/db_sqlite", readOnly: false)!
    return [
        database.execute("CREATE TABLE t5 (key BLOB, value BLOB)"),
        database.execute("CREATE UNIQUE INDEX t5_key ON t5 (key)"),
        database.execute("INSERT INTO t5 (key, value) VALUES (x'01', x'0011')")
    ]
}

func queriesProbe(_ op: [Any]) -> [Any] {
    let root = directory + "/queries"
    let source = root + "/source"
    let exported = root + "/export"
    var result: [Any] = []
    queriesQueue.sync {
        switch op[1] as! String {
        case "seedLegacy": result = queriesSeedLegacy(source)
        case "openMissing":
            let store = queriesOpen(root + "/missing", readOnly: true)
            result = [store != nil]
            store?.internalClose()
        case "openWithoutCredentials":
            let store = queriesOpen(exported, readOnly: true)
            result = [store != nil]
            store?.internalClose()
        case "checkpointWAL":
            result = queriesCheckpointWAL(source, row: op[2] as! String, value: op[3] as! String)
        case "source", "export":
            let isExport = op[1] as! String == "export"
            let store = queriesOpen(isExport ? exported : source, credentials: isExport ? queriesExportKey : nil)!
            defer { store.internalClose() }
            result = queriesActions(op.dropFirst(2).map { $0 as! [Any] }, store: store, source: source, exported: exported)
        default: fatalError("unknown ValueBox queries store")
        }
    }
    return result
}

private func queriesCheckpointWAL(_ source: String, row: String, value: String) -> [Any] {
    let path = source + "/db_sqlite"
    let store = queriesOpen(source)!
    let writer = Database(path, readOnly: false)!
    defer {
        store.internalClose()
        withExtendedLifetime(writer) {}
    }

    let table = queriesTable("binary")
    let rowKey = key(row)
    let rowHex = hex(bytes(row))
    let valueHex = hex(bytes(value))
    precondition(writer.execute("PRAGMA wal_autocheckpoint=0"))
    precondition(writer.execute("UPDATE t\(table.id) SET value=x'\(valueHex)' WHERE key=x'\(rowHex)'"))

    func read(_ store: SqliteValueBox) -> Any {
        store.get(table, key: rowKey).map { hex($0.makeData()) as Any } ?? NSNull()
    }
    func readMainFile(_ name: String) -> Any {
        let snapshot = source + "/" + name
        let files = FileManager.default
        try! files.createDirectory(atPath: snapshot, withIntermediateDirectories: true)
        try! files.copyItem(atPath: path, toPath: snapshot + "/db_sqlite")
        let copy = queriesOpen(snapshot)!
        defer { copy.internalClose() }
        return read(copy)
    }

    let before = readMainFile("before-checkpoint")
    let live = read(store)
    store.checkpoint()
    return [before, live, readMainFile("after-checkpoint")]
}

private func queriesReload(_ reader: SqliteValueBox, source: String) -> [Any] {
    let table = queriesTable("late")
    func snapshot() -> [Any] {
        let row = reader.get(table, key: key("01")).map { hex($0.makeData()) as Any } ?? NSNull()
        let results = queriesSearch(reader, table: queriesLateFTS, query: "signal", collection: "new", tags: nil, stop: 0)
        return [row, results]
    }

    let writer = queriesOpen(source)!
    defer { writer.internalClose() }
    writer.begin()
    writer.set(table, key: key("01"), value: MemoryBuffer(data: bytes("1042")))
    writer.fullTextSet(queriesLateFTS, collectionId: "new", itemId: "fresh", contents: "bright signal", tags: "")
    writer.commit()
    let before = snapshot()
    reader.reloadTables()
    return [before, snapshot()]
}

private func queriesSearch(_ store: SqliteValueBox, table: ValueBoxFullTextTable, query: String, collection: String?, tags: String?, stop: Int) -> [[String]] {
    var matches: [[String]] = []
    store.fullTextMatch(table, collectionId: collection, query: query, tags: tags, values: { collection, item in
        matches.append([collection, item])
        return stop <= 0 || matches.count < stop
    })
    return matches.sorted { $0.lexicographicallyPrecedes($1) }
}

private func queriesActions(_ actions: [[Any]], store: SqliteValueBox, source: String, exported: String) -> [Any] {
    var reads: [Any] = []
    for action in actions {
        switch action[0] as! String {
        case "begin": store.begin()
        case "commit": store.commit()
        case "checkpoint": store.checkpoint()
        case "observeHook":
            let table = Table(valueBox: store, table: queriesTable(action[2]), useCaches: action[3] as! Bool)
            let log = Atomic<[String]>(value: [])
            func state() -> [Any] {
                [table.table.id, table.useCaches, table.memoryCacheEntryCount, table.memoryCacheEntryLimit]
            }
            let before = state()
            setPostboxLogger({ message in _ = log.modify { $0 + [message] } }, sync: { _ = log.modify { $0 + ["sync"] } })
            switch action[1] as! String {
            case "clear": table.clearMemoryCache()
            case "age": table.ageMemoryCache()
            case "beforeCommit": table.beforeCommit()
            case "beginStats": store.beginStats()
            case "endStats": store.endStats()
            default: fatalError("unknown hook")
            }
            setPostboxLogger({ _ in }, sync: {})
            reads.append([before, state(), log.swap([])] as [Any])
        case "statsBegin": store.beginStats()
        case "statsEnd": store.endStats()
        case "size": reads.append(store.getDatabaseSize())
        case "vacuum": store.vacuum()
        case "release": store.releaseMemory()
        case "reloadNewTables": reads.append(queriesReload(store, source: source))
        case "export": store.exportEncrypted(to: exported, encryptionParameters: queriesExportKey)
        case "get":
            let table = queriesTable(action[1])
            let value = store.get(table, key: queriesKey(action[2], table: table))
            reads.append(value.map { hex($0.makeData()) as Any } ?? NSNull())
        case "set", "ignore":
            let table = queriesTable(action[1])
            let row = queriesKey(action[2], table: table)
            let value = MemoryBuffer(data: bytes(action[3] as! String))
            if action[0] as! String == "set" {
                store.set(table, key: row, value: value)
            } else {
                store.setOrIgnore(table, key: row, value: value)
            }
        case "copy":
            let from = queriesTable(action[1])
            let to = queriesTable(action[3])
            store.copy(fromTable: from, fromKey: queriesKey(action[2], table: from),
                       toTable: to, toKey: queriesKey(action[4], table: to))
        case "clear": store.removeAllFromTable(queriesTable(action[1]))
        case "count": reads.append(store.count(queriesTable(action[1])))
        case "scanInt64":
            var rows: [[String]] = []
            let stop = action[1] as! Int
            store.scanInt64(queriesTable("int64"), values: { row, value in
                rows.append([String(row), hex(value.makeData())])
                return rows.count < stop
            })
            reads.append(rows)
        case "blobRead", "blobReadWrite":
            let table = queriesTable(action[1])
            let row = queriesKey(action[2], table: table)
            var size: Int?
            if action[0] as! String == "blobRead" {
                store.read(table, key: row) { length, _ in size = length }
            } else {
                store.readWrite(table, key: row) { length, _, _ in size = length }
            }
            reads.append(size.map { $0 as Any } ?? NSNull())
        case "index":
            store.fullTextSet(queriesFTS, collectionId: action[1] as! String, itemId: action[2] as! String,
                              contents: action[3] as! String, tags: action[4] as! String)
        case "removeIndex":
            store.fullTextRemove(queriesFTS, itemId: action[1] as! String, secure: action[2] as! Bool)
        case "search", "searchStop":
            let matches = queriesSearch(store, table: queriesFTS, query: action[1] as! String,
                                        collection: action[2] as? String, tags: action[3] as? String, stop: action[4] as! Int)
            if action[0] as! String == "search" {
                reads.append(matches)
            } else {
                reads.append(matches.count)
            }
        default: fatalError("unknown ValueBox query action")
        }
    }
    return reads
}
