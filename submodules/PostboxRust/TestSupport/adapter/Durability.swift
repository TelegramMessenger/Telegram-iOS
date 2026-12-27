import Foundation
@testable import Postbox
import SwiftSignalKit

private let durabilityQueue = Queue(name: "PostboxConformance.Durability")
private let durabilityTable = ValueBoxTable(id: 1000, keyType: .binary, compactValuesOnCreation: true)
private let durabilityIndex = ValueBoxFullTextTable(id: 2000)

private func durabilityParameters(_ input: Any) -> ValueBoxEncryptionParameters? {
    guard let configuration = input as? [Any] else { return nil }
    func credential(_ seed: Int) -> ValueBoxEncryptionParameters.Previous {
        let value = UInt8(seed)
        return .init(key: .init(data: Data(repeating: value, count: 32))!,
                     salt: .init(data: Data(repeating: value &+ 1, count: 16))!)
    }
    let current = credential(configuration[0] as! Int)
    let previous = (configuration[1] as? Int).map(credential)
    return .init(forceEncryptionIfNoSet: configuration[2] as! Bool,
                 key: current.key, salt: current.salt, previous: previous)
}

private func durabilityState(_ state: ValueBoxDatabaseKeyState) -> [Any] {
    switch state {
    case .missing: return ["missing"]
    case .plaintext: return ["plaintext"]
    case .current: return ["current"]
    case .previous: return ["previous"]
    case .unreadable: return ["unreadable"]
    case let .unavailable(code): return ["unavailable", code]
    }
}

private func durabilityMigration(_ result: ValueBoxDatabaseMigrationResult) -> [Any] {
    switch result {
    case .missing: return ["missing"]
    case .alreadyCurrent: return ["alreadyCurrent"]
    case .plaintextKept: return ["plaintextKept"]
    case let .migrated(from): return ["migrated", durabilityState(from)]
    case .unreadable: return ["unreadable"]
    case let .unavailable(code): return ["unavailable", code]
    case let .failed(from, reason): return ["failed", durabilityState(from), reason]
    }
}

private func durabilityStorePath(_ name: String) -> String {
    precondition(!name.isEmpty && name.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 })
    return directory + "/durability/" + name
}

func durabilityProbe(_ op: [Any]) -> [Any] {
    let path = durabilityStorePath(op[1] as! String)
    let actions = op.dropFirst(2).map { $0 as! [Any] }
    var reads: [Any] = []
    durabilityQueue.sync {
        reads = actions.map { durabilityAction($0, path: path) }
    }
    return reads
}

private func durabilityAction(_ action: [Any], path: String) -> Any {
    let database = path + "/db_sqlite"
    switch action[0] as! String {
    case "probe":
        return durabilityState(SqliteValueBox.probeDatabaseKeyState(basePath: path, encryptionParameters: durabilityParameters(action[1])!))
    case "migrate":
        let stop = action[2] as? String
        let available = (action[3] as? NSNumber)?.int64Value
        var phases: [String] = []
        SqliteValueBox.setReencryptionStepObserver(databasePath: database) { step in
            phases.append(step.rawValue)
            return step.rawValue != stop
        }
        if let available = available {
            SqliteValueBox.setReencryptionFreeSpaceProvider(databasePath: database, { available })
        }
        defer {
            SqliteValueBox.setReencryptionStepObserver(databasePath: database, nil)
            SqliteValueBox.setReencryptionFreeSpaceProvider(databasePath: database, nil)
        }
        let result = SqliteValueBox.migrateDatabaseEncryption(basePath: path, encryptionParameters: durabilityParameters(action[1])!)
        return [durabilityMigration(result), phases] as [Any]
    case "open":
        let mode: (temporary: Bool, readOnly: Bool, removeOnError: Bool)
        switch action[2] as! String {
        case "reader": mode = (true, true, true)
        case "temporary": mode = (true, false, true)
        case "nonOwner": mode = (false, false, false)
        case "owner": mode = (false, false, true)
        default: fatalError("unknown ValueBox durability connection mode")
        }
        return durabilityOpen(path, parameters: durabilityParameters(action[1]), isTemporary: mode.temporary,
                              isReadOnly: mode.readOnly, removeOnError: mode.removeOnError, operations: action[3] as! [[Any]])
    case "files":
        return [
            FileManager.default.fileExists(atPath: database),
            FileManager.default.fileExists(atPath: SqliteValueBox.reencryptionDirectoryPath(databasePath: database))
        ]
    case "header":
        guard let handle = FileHandle(forReadingAtPath: database) else { return NSNull() }
        defer { handle.closeFile() }
        let data = handle.readData(ofLength: 20)
        guard data.count == 20 else { return NSNull() }
        return [hex(Data(data.prefix(16))), hex(data.subdata(in: 18..<20))]
    default: fatalError("unknown ValueBox durability action")
    }
}

private func durabilityOpen(_ path: String, parameters: ValueBoxEncryptionParameters?, isTemporary: Bool, isReadOnly: Bool, removeOnError: Bool, operations: [[Any]]) -> [Any] {
    var progress: [Float] = []
    let store = SqliteValueBox(basePath: path, queue: durabilityQueue, isTemporary: isTemporary,
                               isReadOnly: isReadOnly, useCaches: false, removeDatabaseOnError: removeOnError,
                               encryptionParameters: parameters, upgradeProgress: { progress.append($0) })
    guard let store = store else { return [false, progress, [] as [Any]] }
    defer { store.internalClose() }
    store.begin()
    let reads = durabilityTransaction(store, operations: operations)
    store.commit()
    return [true, progress, reads]
}

private func durabilityTransaction(_ store: SqliteValueBox, operations: [[Any]]) -> [Any] {
    var reads: [Any] = []
    for operation in operations {
        switch operation[0] as! String {
        case "put":
            store.set(durabilityTable, key: key(operation[1] as! String), value: MemoryBuffer(data: bytes(operation[2] as! String)))
        case "get":
            let value = store.get(durabilityTable, key: key(operation[1] as! String))
            reads.append(value.map { hex($0.makeData()) as Any } ?? NSNull())
        case "scan":
            var rows: [[String]] = []
            store.scan(durabilityTable, values: { key, value in
                rows.append([key.description, hex(value.makeData())])
                return true
            })
            reads.append(rows)
        case "index":
            store.fullTextSet(durabilityIndex, collectionId: operation[1] as! String, itemId: operation[2] as! String,
                              contents: operation[3] as! String, tags: "")
        case "search":
            var matches: [[String]] = []
            store.fullTextMatch(durabilityIndex, collectionId: operation[1] as? String, query: operation[2] as! String, tags: nil, values: { collection, item in
                matches.append([collection, item])
                return true
            })
            reads.append(matches)
        default: fatalError("unknown ValueBox durability transaction operation")
        }
    }
    return reads
}
