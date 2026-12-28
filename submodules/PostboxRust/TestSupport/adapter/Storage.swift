import Foundation
@testable import Postbox
import SwiftSignalKit

private let storageQueue = Queue(name: "PostboxConformance.ValueBox")

private func storageTable(_ layout: String) -> ValueBoxTable {
    switch layout {
    case "binary": return ValueBoxTable(id: 1, keyType: .binary, compactValuesOnCreation: false)
    case "compact": return ValueBoxTable(id: 2, keyType: .binary, compactValuesOnCreation: true)
    case "int64": return ValueBoxTable(id: 3, keyType: .int64, compactValuesOnCreation: false)
    case "spare": return ValueBoxTable(id: 4, keyType: .binary, compactValuesOnCreation: false)
    default: fatalError("unknown ValueBox table layout")
    }
}

private func storageKey(_ value: Any, table: ValueBoxTable) -> ValueBoxKey {
    let encoded = value as! String
    if table.keyType == .binary {
        return key(encoded)
    }
    let result = ValueBoxKey(length: 8)
    result.setInt64(0, value: Int64(encoded)!)
    return result
}

private func storageKeyString(_ value: ValueBoxKey, table: ValueBoxTable) -> String {
    switch table.keyType {
    case .binary: return value.description
    case .int64: return String(value.getInt64(0))
    }
}

private func storageOpen(_ path: String, temporary: Bool = false, readOnly: Bool = false, owner: Bool = false) -> SqliteValueBox? {
    SqliteValueBox(basePath: path, queue: storageQueue, isTemporary: temporary, isReadOnly: readOnly, useCaches: true, removeDatabaseOnError: owner, encryptionParameters: nil, upgradeProgress: { _ in })
}

private func storageKeyProbe(_ action: [Any]) -> Any {
    switch action[0] as! String {
    case "hashPair":
        let lhs = key(action[1] as! String), rhs = key(action[2] as! String)
        var first = Hasher()
        if let prefix = action[3] as? Int { first.combine(prefix) }
        var second = first
        lhs.hash(into: &first)
        rhs.hash(into: &second)
        return [lhs == rhs, String(first.finalize()), String(second.finalize())] as [Any]
    case "compare":
        let lhs = key(action[1] as! String), rhs = key(action[2] as! String)
        return [lhs < rhs, lhs == rhs, lhs.isPrefix(to: rhs)]
    case "successor": return key(action[1] as! String).successor.description
    case "predecessor": return key(action[1] as! String).predecessor.description
    case "reverse": return key(action[1] as! String).reversed.description
    case "concat": return (key(action[1] as! String) + key(action[2] as! String)).description
    case "slice":
        let value = key(action[1] as! String)
        let start = action[2] as! Int, length = action[3] as! Int
        return [value.prefix(start).description, hex(value.getData(start, length: length)), hex(value.getMemoryBuffer(start, length: length).makeData()), hex(value.toMemoryBuffer().makeData())]
    case "string":
        let value = ValueBoxKey(action[1] as! String)
        let start = action[2] as! Int, end = action[3] as! Int
        return [value.description, value.stringValue, value.substringValue(start..<end).map { $0 as Any } ?? NSNull()] as [Any]
    case "integers":
        let value = ValueBoxKey(length: 22)
        value.setUInt8(0, value: UInt8(action[1] as! Int))
        value.setInt8(1, value: Int8(action[2] as! Int))
        value.setInt32(2, value: Int32(action[3] as! Int))
        value.setUInt32(6, value: UInt32(action[4] as! Int))
        value.setInt64(10, value: Int64(action[5] as! String)!)
        value.setUInt16(18, value: UInt16(action[6] as! Int))
        value.setData(20, value: bytes(action[7] as! String))
        return [
            value.description, value.getUInt8(0), value.getInt8(1), value.getInt32(2), value.getUInt32(6),
            String(value.getInt64(10)), value.getUInt16(18), hex(value.getData(20, length: 2))
        ] as [Any]
    default: fatalError("unknown ValueBox key action")
    }
}

private func storageRecoveryProbe(_ action: [Any], path: String) -> Any {
    let database = path + "/db_sqlite"
    switch action[0] as! String {
    case "failure":
        let code: Int32
        switch action[1] as! String {
        case "permission": code = EPERM
        case "io": code = EIO
        default: fatalError("unknown ValueBox open failure")
        }
        let permitsWipe = SqliteValueBox.shouldWipeAfterOpenFailure(databasePath: database, systemErrno: code)
        return [permitsWipe, SqliteValueBox.consecutiveOpenFailures(databasePath: database)] as [Any]
    case "open":
        let store = storageOpen(path, temporary: action[1] as! Bool, readOnly: action[2] as! Bool, owner: action[3] as! Bool)
        defer { store?.internalClose() }
        let permitsWipe = store.map { $0.removeDatabaseOnError as Any } ?? NSNull()
        return [store != nil, permitsWipe, SqliteValueBox.consecutiveOpenFailures(databasePath: database)] as [Any]
    default: fatalError("unknown ValueBox recovery action")
    }
}

func storageProbe(_ op: [Any]) -> [Any] {
    let layout = op[1] as! String
    let actions = op.dropFirst(2).map { $0 as! [Any] }
    if layout == "key" { return actions.map(storageKeyProbe) }
    let path = directory + "/valuebox"
    var result: [Any] = []
    storageQueue.sync {
        if layout == "recovery" {
            try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            result = actions.map { storageRecoveryProbe($0, path: path) }
        } else {
            let store = storageOpen(path)!
            defer { store.internalClose() }
            result = storageActions(actions, store: store, table: storageTable(layout))
        }
    }
    return result
}

private func storageActions(_ actions: [[Any]], store: SqliteValueBox, table: ValueBoxTable) -> [Any] {
    func decode(_ value: Any) -> ValueBoxKey { storageKey(value, table: table) }
    func encode(_ value: ValueBoxKey) -> String { storageKeyString(value, table: table) }
    func value(_ hexString: Any) -> MemoryBuffer { MemoryBuffer(data: bytes(hexString as! String)) }

    var reads: [Any] = []
    for action in actions {
        let name = action[0] as! String
        switch name {
        case "begin": store.begin()
        case "commit": store.commit()
        case "checkpoint": store.checkpoint()
        case "set": store.set(table, key: decode(action[1]), value: value(action[2]))
        case "setOrIgnore": store.setOrIgnore(table, key: decode(action[1]), value: value(action[2]))
        case "get":
            reads.append(store.get(table, key: decode(action[1])).map { hex($0.makeData()) as Any } ?? NSNull())
        case "exists": reads.append(store.exists(table, key: decode(action[1])))
        case "remove": store.remove(table, key: decode(action[1]), secure: action[2] as! Bool)
        case "removeRange": store.removeRange(table, start: decode(action[1]), end: decode(action[2]))
        case "count": reads.append(store.count(table))
        case "countRange": reads.append(store.count(table, start: decode(action[1]), end: decode(action[2])))
        case "copy":
            let target = storageTable(action[2] as! String)
            store.copy(fromTable: table, fromKey: decode(action[1]), toTable: target, toKey: storageKey(action[3], table: target))
        case "rename": store.renameTable(table, to: storageTable(action[1] as! String))
        case "clear": store.removeAllFromTable(table)
        case "removeTable": store.removeTable(table)
        case "drop": store.drop()
        case "range", "rangeKeys":
            let start = decode(action[1]), end = decode(action[2])
            let limit = action[3] as! Int, stop = action[4] as! Int
            var rows: [Any] = []
            if name == "range" {
                store.range(table, start: start, end: end, values: { key, value in
                    rows.append([encode(key), hex(value.makeData())])
                    return stop <= 0 || rows.count < stop
                }, limit: limit)
            } else {
                store.range(table, start: start, end: end, keys: { key in
                    rows.append(encode(key))
                    return stop <= 0 || rows.count < stop
                }, limit: limit)
            }
            reads.append(rows)
        case "filteredRange", "filteredRangeKeys":
            let start = decode(action[1]), end = decode(action[2])
            let limit = action[3] as! Int
            let skipped = Set(action[4] as! [String])
            let stop = action[5] as? String
            var visited: [String] = []
            var accepted: [Any] = []
            func filter(_ key: String, row: Any) -> ValueBoxFilterResult {
                visited.append(key)
                if key == stop { return .stop }
                if skipped.contains(key) { return .skip }
                accepted.append(row)
                return .accept
            }

            if name == "filteredRange" {
                store.filteredRange(table, start: start, end: end, values: { key, value in
                    let encoded = encode(key)
                    return filter(encoded, row: [encoded, hex(value.makeData())])
                }, limit: limit)
            } else {
                store.filteredRange(table, start: start, end: end, keys: { key in
                    let encoded = encode(key)
                    return filter(encoded, row: encoded)
                }, limit: limit)
            }
            reads.append([accepted, visited] as [Any])
        case "scan", "scanKeys":
            reads.append(storageScan(store, table: table, keysOnly: name == "scanKeys", stop: action[1] as! Int))
        default: fatalError("unknown ValueBox action")
        }
    }
    return reads
}

private func storageScan(_ store: SqliteValueBox, table: ValueBoxTable, keysOnly: Bool, stop: Int) -> [Any] {
    var rows: [Any] = []
    func append(_ row: Any) -> Bool {
        rows.append(row)
        return stop <= 0 || rows.count < stop
    }
    switch (table.keyType, keysOnly) {
    case (.binary, false): store.scan(table, values: { append([$0.description, hex($1.makeData())]) })
    case (.binary, true): store.scan(table, keys: { append($0.description) })
    case (.int64, false): store.scanInt64(table, values: { append([String($0), hex($1.makeData())]) })
    case (.int64, true): store.scanInt64(table, keys: { append(String($0)) })
    }
    return rows
}
