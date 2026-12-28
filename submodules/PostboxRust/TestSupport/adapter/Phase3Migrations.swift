import Foundation
@testable import Postbox
import SwiftSignalKit

private final class Phase3MigrationMedia: Media {
    static let typeHash: Int32 = Int32(bitPattern: 0x5033_4d47)
    static let register: Void = {
        declareEncodable(typeHash: Phase3MigrationMedia.typeHash, { Phase3MigrationMedia(decoder: $0) })
    }()

    let id: MediaId?
    let peerIds: [PeerId] = []

    init(decoder: PostboxDecoder) {
        self.id = decoder.decodeOptionalInt64ForKey("i").map { MediaId(namespace: 1, id: $0) }
    }

    func encode(_ encoder: PostboxEncoder) {
        if let id {
            encoder.encodeInt64(id.id, forKey: "i")
        }
    }

    func isEqual(to other: Media) -> Bool {
        guard let other = other as? Phase3MigrationMedia else { return false }
        return self.id == other.id
    }

    func isSemanticallyEqual(to other: Media) -> Bool {
        return self.isEqual(to: other)
    }
}

private let phase3MigrationTempBox: Void = {
    TempBox.initializeShared(basePath: directory + "/p3mig-tempbox", processType: "p3mig", launchSpecificId: 1)
}()

private func p3MigUpgradeKind(_ operation: PostboxUpgradeOperation) -> String {
    switch operation {
    case .inplace: return "inplace"
    case .standalone: return "standalone"
    }
}

private func p3MigTable(_ id: Int32) -> ValueBoxTable {
    switch id {
    case 2, 3, 14, 19:
        return ValueBoxTable(id: id, keyType: .int64, compactValuesOnCreation: false)
    case 8:
        return ValueBoxTable(id: id, keyType: .int64, compactValuesOnCreation: true)
    case 6, 7, 31, 35, 99:
        return ValueBoxTable(id: id, keyType: .binary, compactValuesOnCreation: false)
    default:
        return ValueBoxTable(id: id, keyType: .binary, compactValuesOnCreation: true)
    }
}

private func p3MigBasisPoints(_ value: Float) -> Int {
    return Int((Double(value) * 10000.0).rounded())
}

private func p3MigRunQueries(_ db: SqliteValueBox, _ queries: [[Any]]) -> [Any] {
    var out: [Any] = []
    for query in queries {
        let tableId = (query[0] as! NSNumber).int32Value
        let table = p3MigTable(tableId)
        if query.count == 2, let kind = query[1] as? String, kind == "count" {
            out.append(db.count(table))
        } else if query.count == 2, let kind = query[1] as? String, kind == "keys" {
            var keys: [String] = []
            if table.keyType == .int64 {
                db.scanInt64(table, keys: { k in
                    keys.append(String(format: "%016llx", UInt64(bitPattern: k)))
                    return true
                })
            } else {
                db.scan(table, keys: { k in
                    keys.append(hex(k.getData(0, length: k.length)))
                    return true
                })
            }
            out.append(keys)
        } else {
            let rowKey = key(query[1] as! String)
            if query.count == 3, query[2] as? String == "exists" {
                out.append(db.exists(table, key: rowKey))
            } else {
                out.append(db.get(table, key: rowKey).map { hex($0.makeData()) as Any } ?? NSNull())
            }
        }
    }
    return out
}

private func p3MigSeedStore(
    _ dbPath: String,
    queue: Queue,
    version: Int32?,
    masterClientId: Int64,
    seeds: [[Any]],
    encrypted: Bool
) {
    let params = encrypted ? encryption : nil
    queue.sync {
        let db = SqliteValueBox(
            basePath: dbPath,
            queue: queue,
            isTemporary: false,
            isReadOnly: false,
            useCaches: false,
            removeDatabaseOnError: true,
            encryptionParameters: params,
            upgradeProgress: { _ in }
        )!
        defer { db.internalClose() }
        let metadata = MetadataTable(valueBox: db, table: MetadataTable.tableSpec(0), useCaches: false)
        db.begin()
        if let version {
            metadata.setUserVersion(version)
        }
        metadata.setMasterClientId(masterClientId)
        for row in seeds {
            let table = p3MigTable((row[0] as! NSNumber).int32Value)
            db.set(table, key: key(row[1] as! String), value: MemoryBuffer(data: bytes(row[2] as! String)))
        }
        db.commit()
    }
}

private func p3MigOpenRaw(_ dbPath: String, _ queue: Queue) -> SqliteValueBox {
    SqliteValueBox(basePath: dbPath, queue: queue, isTemporary: false, isReadOnly: false,
        useCaches: false, removeDatabaseOnError: false, encryptionParameters: nil, upgradeProgress: { _ in })!
}

private func p3MigStep(_ op: [Any]) -> [Any] {
    let start = (op[2] as! NSNumber).int32Value
    let seeds = op[3] as! [[Any]]
    let queries = op[4] as! [[Any]]
    let masterClientId: Int64 = op.count > 5 ? (op[5] as! NSNumber).int64Value : 1234
    let operations = registeredUpgrades()
    guard let operation = operations[start] else { return [NSNull()] }

    let root = URL(fileURLWithPath: directory).appendingPathComponent("p3mig-step-\(UUID().uuidString)")
    let dbPath = root.appendingPathComponent("db").path
    defer { try? FileManager.default.removeItem(at: root) }

    let queue = Queue(name: "postbox-p3mig-step")
    let metadataSpec = MetadataTable.tableSpec(0)

    p3MigSeedStore(dbPath, queue: queue, version: start, masterClientId: masterClientId, seeds: seeds, encrypted: false)

    var reads: [Any] = []
    queue.sync {
        var progressLog: [Int] = []
        var standaloneReturnedNil = true
        var beforeVersion: Any = NSNull()
        do {
            let db = p3MigOpenRaw(dbPath, queue)
            let metadata = MetadataTable(valueBox: db, table: metadataSpec, useCaches: false)
            beforeVersion = metadata.userVersion().map { $0 as Any } ?? NSNull()
            switch operation {
            case let .inplace(migrate):
                db.begin()
                migrate(metadata, db, { p in progressLog.append(p3MigBasisPoints(p)) })
                db.commit()
                db.internalClose()
            case let .standalone(migrate):
                let newPath = migrate(queue, root.path, db, encryption.withForceEncryptionIfNoSet(false), { p in
                    progressLog.append(p3MigBasisPoints(p))
                })
                standaloneReturnedNil = (newPath == nil)
                if let newPath {
                    db.internalClose()
                    try! FileManager.default.removeItem(atPath: dbPath)
                    try! FileManager.default.moveItem(atPath: newPath, toPath: dbPath)
                } else {
                    db.internalClose()
                }
            }
        }
        let reopened = p3MigOpenRaw(dbPath, queue)
        defer { reopened.internalClose() }
        let metadata = MetadataTable(valueBox: reopened, table: metadataSpec, useCaches: false)
        reads = [
            p3MigUpgradeKind(operation),
            beforeVersion,
            metadata.userVersion().map { $0 as Any } ?? NSNull(),
            metadata.masterClientId(),
            standaloneReturnedNil,
            progressLog,
        ]
        reads.append(contentsOf: p3MigRunQueries(reopened, queries))
    }
    return reads
}

private func p3MigStepChain(_ op: [Any]) -> [Any] {
    let start = (op[2] as! NSNumber).int32Value
    let end = (op[3] as! NSNumber).int32Value
    let seeds = op[4] as! [[Any]]
    let queries = op[5] as! [[Any]]
    let operations = registeredUpgrades()

    let root = URL(fileURLWithPath: directory).appendingPathComponent("p3mig-chain-\(UUID().uuidString)")
    let dbPath = root.appendingPathComponent("db").path
    defer { try? FileManager.default.removeItem(at: root) }

    let queue = Queue(name: "postbox-p3mig-chain")
    let metadataSpec = MetadataTable.tableSpec(0)

    p3MigSeedStore(dbPath, queue: queue, version: start, masterClientId: 4242, seeds: seeds, encrypted: false)

    var result: [Any] = []
    queue.sync {
        var stepRecords: [[Any]] = []
        var current = start
        while current < end {
            guard let operation = operations[current] else {
                fatalError("missing upgrade for \(current)")
            }
            var progressLog: [Int] = []
            do {
                let db = p3MigOpenRaw(dbPath, queue)
                let metadata = MetadataTable(valueBox: db, table: metadataSpec, useCaches: false)
                let observedBefore = metadata.userVersion()!
                switch operation {
                case let .inplace(migrate):
                    db.begin()
                    migrate(metadata, db, { p in progressLog.append(p3MigBasisPoints(p)) })
                    db.commit()
                    db.internalClose()
                case let .standalone(migrate):
                    if let newPath = migrate(queue, root.path, db, encryption.withForceEncryptionIfNoSet(false), { p in
                        progressLog.append(p3MigBasisPoints(p))
                    }) {
                        db.internalClose()
                        try! FileManager.default.removeItem(atPath: dbPath)
                        try! FileManager.default.moveItem(atPath: newPath, toPath: dbPath)
                    } else {
                        db.internalClose()
                    }
                }
                let verify = p3MigOpenRaw(dbPath, queue)
                let verifyMeta = MetadataTable(valueBox: verify, table: metadataSpec, useCaches: false)
                let observedAfter = verifyMeta.userVersion()!
                verify.internalClose()
                stepRecords.append([observedBefore, p3MigUpgradeKind(operation), observedAfter, progressLog])
                current = observedAfter
            }
        }
        let finalDb = p3MigOpenRaw(dbPath, queue)
        defer { finalDb.internalClose() }
        let finalMeta = MetadataTable(valueBox: finalDb, table: metadataSpec, useCaches: false)
        result = [
            stepRecords,
            finalMeta.userVersion().map { $0 as Any } ?? NSNull(),
            finalMeta.masterClientId(),
        ]
        result.append(contentsOf: p3MigRunQueries(finalDb, queries))
    }
    return result
}

private func p3MigOpenChain(_ op: [Any]) -> [Any] {
    let startVersion = (op[2] as? NSNumber)?.int32Value
    let seeds = op[3] as! [[Any]]
    let actions = op[4] as! [[Any]]
    let encryptedSeed: Bool = op.count > 5 ? (op[5] as! NSNumber).boolValue : false

    let root = URL(fileURLWithPath: directory).appendingPathComponent("p3mig-open-\(UUID().uuidString)")
    let dbPath = root.appendingPathComponent("db").path
    defer { try? FileManager.default.removeItem(at: root) }

    let queue = Queue(name: "postbox-p3mig-open")
    p3MigSeedStore(dbPath, queue: queue, version: startVersion, masterClientId: 7777, seeds: seeds, encrypted: encryptedSeed)

    var activePostbox: Postbox?
    var results: [Any] = []

    func closeActive() {
        if activePostbox != nil {
            activePostbox = nil
            Postbox.sharedQueue.sync {}
        }
    }
    defer { closeActive() }

    for action in actions {
        let kind = action[0] as! String
        switch kind {
        case "open":
            closeActive()
            let mode = action[1] as! String
            let encrypted = (action[2] as! NSNumber).boolValue
            let options: (main: Bool, temporary: Bool, readonly: Bool, copy: Bool, owner: Bool)
            switch mode {
            case "owner": options = (true, false, false, false, true)
            case "non-owner": options = (false, false, false, false, false)
            case "temporary": options = (false, true, false, false, false)
            case "reader": options = (false, true, true, false, false)
            case "copy": options = (true, false, false, true, false)
            default: fatalError("unknown p3mig open mode: \(mode)")
            }
            if options.copy { _ = phase3MigrationTempBox }
            let params = encryption.withForceEncryptionIfNoSet(encrypted)
            let progress = Atomic<[Int]>(value: [])
            let outcome: PostboxResult = first(openPostbox(
                basePath: root.path,
                seedConfiguration: seed,
                encryptionParameters: params,
                timestampForAbsoluteTimeBasedOperations: 0,
                isMainProcess: options.main,
                isTemporary: options.temporary,
                isReadOnly: options.readonly,
                useCopy: options.copy,
                useCaches: false,
                removeDatabaseOnError: options.owner
            ) |> mapToSignal { update -> Signal<PostboxResult, NoError> in
                switch update {
                case let .upgrading(value):
                    _ = progress.modify { $0 + [p3MigBasisPoints(value)] }
                    return .complete()
                case .error:
                    return .single(.error)
                case let .postbox(postbox):
                    return combineLatest(postbox.mediaBox.storageBox.totalSize(), postbox.mediaBox.cacheStorageBox.totalSize())
                        |> map { _ in .postbox(postbox) }
                }
            })
            switch outcome {
            case .error:
                results.append(["error", progress.swap([])])
            case let .postbox(postbox):
                activePostbox = postbox
                first(postbox.transaction { _ in () })
                results.append(["open", progress.swap([])])
            case .upgrading:
                fatalError("unexpected terminal upgrading state")
            }
        case "tx-get-pref":
            let pb = activePostbox!
            let k = action[1] as! String
            let val: Any = first(pb.transaction { tx in
                observed(tx.getPreferencesEntry(key: key(k)))
            })
            results.append(val)
        case "tx-put-pref":
            let pb = activePostbox!
            let k = action[1] as! String
            let v = action[2] as! String
            first(pb.transaction { tx in
                tx.setPreferencesEntry(key: key(k), value: PreferencesEntry(data: bytes(v)))
            })
            results.append(true)
        case "tx-get-msg":
            let pb = activePostbox!
            let peerNs = (action[1] as! NSNumber).int32Value
            let peerId = (action[2] as! NSNumber).int64Value
            let msgNs = (action[3] as! NSNumber).int32Value
            let msgId = (action[4] as! NSNumber).int32Value
            let id = MessageId(
                peerId: PeerId(namespace: ._internalFromInt32Value(peerNs), id: ._internalFromInt64Value(peerId)),
                namespace: msgNs,
                id: msgId
            )
            let observedMsg: Any = first(pb.transaction { tx in
                if let message = tx.getMessage(id) {
                    return [message.id.id, message.timestamp, message.text, message.tags.rawValue] as [Any]
                }
                return NSNull()
            })
            results.append(observedMsg)
        case "close":
            closeActive()
            results.append(true)
        case "inspect":
            closeActive()
            let queries = action[1] as! [[Any]]
            let useEncryption = action.count > 2 ? (action[2] as! NSNumber).boolValue : false
            var inspectResult: [Any] = []
            queue.sync {
                guard let db = SqliteValueBox(
                    basePath: dbPath,
                    queue: queue,
                    isTemporary: true,
                    isReadOnly: true,
                    useCaches: false,
                    removeDatabaseOnError: false,
                    encryptionParameters: useEncryption ? encryption : nil,
                    upgradeProgress: { _ in }
                ) else {
                    inspectResult = ["open-failed"]
                    return
                }
                defer { db.internalClose() }
                let meta = MetadataTable(valueBox: db, table: MetadataTable.tableSpec(0), useCaches: false)
                var row: [Any] = [
                    meta.userVersion().map { $0 as Any } ?? NSNull(),
                    meta.masterClientId(),
                ]
                row.append(contentsOf: p3MigRunQueries(db, queries))
                inspectResult = row
            }
            results.append(inspectResult)
        case "uncommitted-upgrade":
            closeActive()
            let version = (action[1] as! NSNumber).int32Value
            let operations = registeredUpgrades()
            guard case let .inplace(migrate)? = operations[version] else {
                fatalError("expected inplace upgrade for \(version)")
            }
            var stepInfo: [Any] = []
            queue.sync {
                let db = p3MigOpenRaw(dbPath, queue)
                let meta = MetadataTable(valueBox: db, table: MetadataTable.tableSpec(0), useCaches: false)
                let before = meta.userVersion().map { $0 as Any } ?? NSNull()
                var progressLog: [Int] = []
                db.begin()
                migrate(meta, db, { p in progressLog.append(p3MigBasisPoints(p)) })
                db.internalClose()
                stepInfo = [before, progressLog]
            }
            results.append(stepInfo)
        case "busy-open-attempt":
            closeActive()
            let mode = action[1] as! String
            let holder = Database(dbPath + "/db_sqlite", readOnly: false)!
            let modeOk = holder.execute("PRAGMA locking_mode=EXCLUSIVE")
            let beginOk = holder.execute("BEGIN IMMEDIATE")
            let writeOk = holder.execute("CREATE TABLE p3mig_lock_hold (v INTEGER)")
            let isTemp = (mode == "temporary" || mode == "reader")
            let isRo = (mode == "reader")
            let progress = Atomic<[Int]>(value: [])
            let outcome: PostboxResult = first(openPostbox(
                basePath: root.path,
                seedConfiguration: seed,
                encryptionParameters: encryption.withForceEncryptionIfNoSet(false),
                timestampForAbsoluteTimeBasedOperations: 0,
                isMainProcess: false,
                isTemporary: isTemp,
                isReadOnly: isRo,
                useCopy: false,
                useCaches: false,
                removeDatabaseOnError: false
            ) |> mapToSignal { update -> Signal<PostboxResult, NoError> in
                switch update {
                case let .upgrading(value):
                    _ = progress.modify { $0 + [p3MigBasisPoints(value)] }
                    return .complete()
                case .error:
                    return .single(.error)
                case let .postbox(postbox):
                    return .single(.postbox(postbox))
                }
            })
            let outcomeName: String
            switch outcome {
            case .error: outcomeName = "error"
            case .postbox: outcomeName = "open"
            case .upgrading: outcomeName = "upgrading"
            }
            let rollbackOk = holder.execute("ROLLBACK")
            let closedOk = SqliteValueBox.closeConnection(holder)
            results.append([[modeOk, beginOk, writeOk], outcomeName, progress.swap([]), [rollbackOk, closedOk]])
        case "corrupt-db":
            closeActive()
            let payload = bytes(action[1] as! String)
            for suffix in ["", "-wal", "-shm"] {
                let target = dbPath + "/db_sqlite" + suffix
                if suffix.isEmpty {
                    try! payload.write(to: URL(fileURLWithPath: target))
                } else {
                    let _ = try? FileManager.default.removeItem(atPath: target)
                }
            }
            results.append(true)
        case "file-head":
            closeActive()
            let count = (action[1] as! NSNumber).intValue
            let data = (try? Data(contentsOf: URL(fileURLWithPath: dbPath + "/db_sqlite"))) ?? Data()
            results.append(hex(data.prefix(count)))
        default:
            fatalError("unknown p3mig open-chain action: \(kind)")
        }
    }

    return results
}

private func p3MigPageCrash(_ op: [Any]) -> [Any] {
    let action = op[1] as! String
    let dbPath = directory + "/store"
    let queue = Queue(name: "postbox-p3mig-page-crash")
    if action == "crash-seed" {
        p3MigSeedStore(dbPath, queue: queue, version: (op[2] as! NSNumber).int32Value,
            masterClientId: (op[3] as! NSNumber).int64Value, seeds: op[4] as! [[Any]], encrypted: false)
        return []
    }

    var reads: [Any] = []
    queue.sync {
        let db = p3MigOpenRaw(dbPath, queue)
        defer { db.internalClose() }
        let metadata = MetadataTable(valueBox: db, table: MetadataTable.tableSpec(0), useCaches: false)
        func metadataReads() -> [Any] {
            [metadata.userVersion().map { $0 as Any } ?? NSNull(), metadata.masterClientId()]
        }

        if action == "crash-inspect" {
            reads = metadataReads() + p3MigRunQueries(db, op[2] as! [[Any]])
            return
        }

        let version = (op[2] as! NSNumber).int32Value
        let cutoff = (op[3] as? NSNumber)?.intValue
        guard case let .inplace(migrate)? = registeredUpgrades()[version] else {
            fatalError("missing in-place upgrade for \(version)")
        }
        func interrupt(_ progress: Int?) -> Never {
            let marker = ["interrupted", progress.map { $0 as Any } ?? NSNull()] + metadataReads()
            responseStream.write(try! JSONSerialization.data(withJSONObject: marker) + Data([10]))
            _exit(77)
        }

        db.begin()
        migrate(metadata, db, { progress in
            let basisPoints = p3MigBasisPoints(progress)
            if let cutoff, basisPoints >= cutoff {
                interrupt(basisPoints)
            }
        })
        precondition(cutoff == nil, "migration did not reach the requested interruption")
        db.commit()
        interrupt(nil)
    }
    return reads
}

func phase3MigrationsProbe(_ op: [Any]) -> [Any] {
    _ = Phase3MigrationMedia.register
    switch op[1] as! String {
    case "registry":
        let ops = registeredUpgrades()
        return (11...26).map { version -> [Any] in
            [Int32(version), ops[Int32(version)].map { p3MigUpgradeKind($0) as Any } ?? NSNull()]
        }
    case "step":
        return p3MigStep(op)
    case "step-chain":
        return p3MigStepChain(op)
    case "open-chain":
        return p3MigOpenChain(op)
    case "crash-seed", "crash-migrate", "crash-inspect":
        return p3MigPageCrash(op)
    default:
        fatalError("unknown phase3MigrationsProbe: \(op)")
    }
}
