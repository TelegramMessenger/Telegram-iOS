import Foundation
@testable import Postbox
import SwiftSignalKit

private func upgradeKind(_ operation: PostboxUpgradeOperation) -> String {
    switch operation {
    case .inplace: return "inplace"
    case .standalone: return "standalone"
    }
}

private func upgradeTable(_ id: Int32) -> ValueBoxTable {
    switch id {
    case 3, 8, 14, 19:
        return ValueBoxTable(id: id, keyType: .int64, compactValuesOnCreation: id == 8)
    case 6, 7, 31:
        return ValueBoxTable(id: id, keyType: .binary, compactValuesOnCreation: false)
    default:
        return ValueBoxTable(id: id, keyType: .binary, compactValuesOnCreation: true)
    }
}

func upgradesProbe(_ op: [Any]) -> [Any] {
    let operations = registeredUpgrades()
    if op.count == 1 {
        return operations.keys.sorted().map { [$0, upgradeKind(operations[$0]!)] as [Any] }
    }

    let start = (op[1] as! NSNumber).int32Value
    guard let operation = operations[start] else { return [] }
    let seeds = op[2] as! [[Any]]
    let queries = op[3] as! [[Any]]
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("postbox-upgrade-\(UUID().uuidString)")
    let dbPath = root.appendingPathComponent("db").path
    defer { try? FileManager.default.removeItem(at: root) }

    let queue = Queue(name: "postbox-upgrade-probe")
    let metadataSpec = MetadataTable.tableSpec(0)
    func open() -> SqliteValueBox {
        SqliteValueBox(basePath: dbPath, queue: queue, isTemporary: false, isReadOnly: false,
            useCaches: false, removeDatabaseOnError: false, encryptionParameters: nil,
            upgradeProgress: { _ in })!
    }

    var reads: [Any] = []
    queue.sync {
        do {
            let db = open()
            let metadata = MetadataTable(valueBox: db, table: metadataSpec, useCaches: false)
            db.begin()
            metadata.setUserVersion(start)
            metadata.setMasterClientId(1234)
            for row in seeds {
                let table = upgradeTable((row[0] as! NSNumber).int32Value)
                db.set(table, key: key(row[1] as! String), value: MemoryBuffer(data: bytes(row[2] as! String)))
            }
            db.commit()
        }
        do {
            let db = open()
            let metadata = MetadataTable(valueBox: db, table: metadataSpec, useCaches: false)
            reads = [upgradeKind(operation), metadata.userVersion() as Any]
            switch operation {
            case let .inplace(migrate):
                db.begin()
                migrate(metadata, db, { _ in })
                db.commit()
            case let .standalone(migrate):
                if let newPath = migrate(queue, root.path, db, encryption, { _ in }) {
                    db.internalClose()
                    try! FileManager.default.removeItem(atPath: dbPath)
                    try! FileManager.default.moveItem(atPath: newPath, toPath: dbPath)
                }
            }
        }
        let reopened = open()
        let metadata = MetadataTable(valueBox: reopened, table: metadataSpec, useCaches: false)
        reads.append(metadata.userVersion() as Any)
        reads.append(metadata.masterClientId())
        for query in queries {
            let table = upgradeTable((query[0] as! NSNumber).int32Value)
            let rowKey = key(query[1] as! String)
            if query.count == 3 && query[2] as? String == "exists" {
                reads.append(reopened.exists(table, key: rowKey))
            } else {
                reads.append(reopened.get(table, key: rowKey).map { hex($0.makeData()) as Any } ?? NSNull())
            }
        }
    }
    return reads
}
