#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias LastbManager = AccountManager<TelegramAccountManagerTypes>
private typealias LastbRecord = AccountRecord<TelegramAccountRecordAttribute>

private let lastbLogger: Void = {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("linked-lastb-logs-\(UUID().uuidString)").path
    let logger = Logger(rootPath: path, basePath: path)
    logger.logToFile = false
    logger.logToConsole = false
    Logger.setSharedLogger(logger)
}()

private func lastbInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func lastbId(_ value: Any?) -> AccountRecordId {
    AccountRecordId(rawValue: lastbInt(value))
}

private func lastbAttributes(_ value: Any?) -> [TelegramAccountRecordAttribute] {
    (value as! [Any]).map { item in
        let fields = item as! [Any]
        switch fields[0] as! String {
        case "sortOrder": return .sortOrder(AccountSortOrderAttribute(order: Int32(lastbInt(fields[1]))))
        case "backup":
            return .backupData(AccountBackupDataAttribute(data: AccountBackupData(masterDatacenterId: 2, peerId: 77, masterDatacenterKey: Data([1, 2, 3]),
                masterDatacenterKeyId: 5, notificationEncryptionKeyId: nil, notificationEncryptionKey: nil, additionalDatacenterKeys: [:])))
        default: return .loggedOut(LoggedOutAccountAttribute())
        }
    }
}

private func lastbAttributeValues(_ values: [TelegramAccountRecordAttribute]) -> [Any] {
    values.map { value -> Any in
        switch value {
        case let .sortOrder(value): return ["sortOrder", value.order] as [Any]
        case .loggedOut: return ["loggedOut"]
        case let .backupData(value):
            let form: String
            switch value.stored {
            case .none: form = "memory"
            case .plain: form = "plain"
            case .sealed: form = "sealed"
            case .unreadable: form = "unreadable"
            }
            return ["backup", form] as [Any]
        default: return ["other"]
        }
    }
}

private func lastbRecordValue(_ record: LastbRecord?) -> Any {
    guard let record else { return NSNull() }
    return [record.id.int64, lastbAttributeValues(record.attributes)] as [Any]
}

private func lastbCurrentValue(_ value: (AccountRecordId, [TelegramAccountRecordAttribute])?) -> Any {
    guard let value else { return NSNull() }
    return [value.0.int64, lastbAttributeValues(value.1)] as [Any]
}

private func lastbChallenge() -> AccountManagerAccessChallenge {
    AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {})
}

private func lastbSeedTables(_ steps: [[Any]], path: String) -> [Any] {
    var result: [Any] = []
    LastbManager.sharedQueue.sync {
        let box = SqliteValueBox(basePath: path + "/db", queue: LastbManager.sharedQueue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in })!
        let metadata = AccountManagerMetadataTable<TelegramAccountRecordAttribute>(valueBox: box, table: AccountManagerMetadataTable<TelegramAccountRecordAttribute>.tableSpec(0), useCaches: false)
        let records = AccountManagerRecordTable<TelegramAccountRecordAttribute>(valueBox: box, table: AccountManagerRecordTable<TelegramAccountRecordAttribute>.tableSpec(1), useCaches: false)
        var recordOperations: [AccountManagerRecordOperation<TelegramAccountRecordAttribute>] = []
        var metadataOperations: [AccountManagerMetadataOperation<TelegramAccountRecordAttribute>] = []
        box.begin()
        for step in steps {
            switch step[0] as! String {
            case "record":
                let id = lastbId(step[1])
                let record = step[2] is NSNull ? nil : LastbRecord(id: id, attributes: lastbAttributes(step[2]), temporarySessionId: nil)
                records.setRecord(id: id, record: record, operations: &recordOperations)
            case "current":
                metadata.setCurrentAccountId(lastbId(step[1]), operations: &metadataOperations)
            case "auth":
                let record = step[1] is NSNull ? nil : AuthAccountRecord<TelegramAccountRecordAttribute>(id: lastbId(step[1]), attributes: lastbAttributes(step[2]))
                metadata.setCurrentAuthAccount(record, operations: &metadataOperations)
            case "foreign":
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: lastbInt(step[1]))
                box.set(AccountManagerRecordTable<TelegramAccountRecordAttribute>.tableSpec(1), key: key, value: ReadBuffer(data: Data([1, 2, 3])))
            case "read":
                result.append(lastbRecordValue(records.getRecord(id: lastbId(step[1]))))
            default:
                let auth = metadata.getCurrentAuthAccount()
                result.append(auth.map { [$0.id.int64, lastbAttributeValues($0.attributes)] as [Any] } ?? NSNull())
            }
        }
        box.commit()
        result.append(recordOperations.map { operation -> Any in
            switch operation {
            case let .set(id, record): return [id.int64, record != nil] as [Any]
            }
        })
        result.append(metadataOperations.map { operation -> Any in
            switch operation {
            case let .updateCurrentAccountId(id): return ["current", id.int64] as [Any]
            case let .updateCurrentAuthAccountRecord(record): return ["auth", record.map { $0.id.int64 as Any } ?? NSNull()] as [Any]
            }
        })
    }
    return result
}

private func lastbCollect<T>(_ signal: Signal<T, NoError>, _ log: Atomic<[Any]>, _ encode: @escaping (T) -> Any) -> Disposable {
    signal.start(next: { value in
        _ = log.modify { $0 + [encode(value)] }
    }, completed: {
        _ = log.modify { $0 + ["completed"] }
    })
}

private func lastbWait(_ condition: @escaping () -> Bool) -> Bool {
    let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
    return XCTWaiter.wait(for: [met], timeout: 25) == .completed
}

func observeLinkedLastbAccount(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = lastbLogger
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("linked-lastb-account-\(UUID().uuidString)").path
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    var manager: LastbManager?
    var watches: [Disposable] = []
    let log = Atomic<[Any]>(value: [])
    var trace: [Any] = []
    defer {
        watches.forEach { $0.dispose() }
        if let manager { host.drainManager(manager) }
        manager = nil
        LastbManager.sharedQueue.sync {}
        try? FileManager.default.removeItem(atPath: path)
    }
    let sealing = LoginKeyCipher(seal: { data in Data([0xEE]) + Data(data.map { $0 ^ 0x5A }) },
        open: { data in data.first == 0xEE ? Data(data.dropFirst().map { $0 ^ 0x5A }) : nil })
    func transaction<T>(_ body: @escaping (AccountManagerModifier<TelegramAccountManagerTypes>) -> T) throws -> T {
        try host.first(manager!.transaction(body))
    }
    func storedRecords() -> [Any] {
        LastbManager.getCurrentRecords(basePath: path)?.records.sorted { $0.id.int64 < $1.id.int64 }.map { lastbRecordValue($0) } ?? []
    }
    for step in input["actions"] as! [[Any]] {
        switch step[0] as! String {
        case "tables":
            trace.append(lastbSeedTables(step[1] as! [[Any]], path: path))
        case "open":
            let value = LastbManager(basePath: path, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true,
                accessChallenge: lastbChallenge(), loginKeyCipher: sealing)
            manager = value
            LastbManager.sharedQueue.sync {}
        case "state":
            trace.append(try transaction { tx -> [Any] in
                let records = tx.getRecords().sorted { $0.id.int64 < $1.id.int64 }.map { lastbRecordValue($0) }
                let auth: Any = tx.getCurrentAuth().map { [$0.id.int64, lastbAttributeValues($0.attributes)] as [Any] } ?? NSNull()
                return [records, lastbCurrentValue(tx.getCurrent()), auth]
            })
        case "set":
            let id = lastbId(step[1])
            let attributes = lastbAttributes(step[2])
            _ = try transaction { tx in
                tx.updateRecord(id) { _ in LastbRecord(id: id, attributes: attributes, temporarySessionId: nil) }
            }
        case "attempts":
            let first = AccessChallengeAttempts(count: Int32(lastbInt(step[1])), bootTimestamp: Int32(lastbInt(step[2])), uptime: Int32(lastbInt(step[3])))
            var second = first
            let same = first == second
            second.uptime += 1
            trace.append([first.count, first.bootTimestamp, first.uptime, same, first == second] as [Any])
        case "resources":
            let resource = LocalFileMediaResource(fileId: lastbInt(step[1]))
            let id = EngineMediaResource.Id(resource.id)
            func name(_ value: String?) -> Any {
                value.map { ($0 as NSString).lastPathComponent as Any } ?? NSNull()
            }
            let resources = manager!.resources
            let before = [name(resources.completedResourcePath(id: id)), name(resources.completedResourcePath(resource: EngineMediaResource(resource)))]
            resources.storeResourceData(id: id, data: Data([4, 5, 6]), synchronous: true)
            let linked = resources.completedResourcePath(resource: EngineMediaResource(resource), pathExtension: "mp4")
            trace.append([before, name(resources.completedResourcePath(id: id)), name(resources.completedResourcePath(resource: EngineMediaResource(resource))),
                name(linked), linked.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }.map { $0.map { Int($0) } as Any } ?? NSNull(),
                name(resources.completedResourcePath(id: id, pathExtension: "bin"))] as [Any])
        case "watchCurrent":
            watches.append(lastbCollect(manager!.currentAccountRecord(allocateIfNotExists: false), log) { lastbCurrentValue($0) })
        case "current":
            let id = lastbId(step[1])
            _ = try transaction { $0.setCurrentId(id) }
        case "log":
            let count = Int(lastbInt(step[1]))
            _ = lastbWait { log.with { $0.count } >= count }
            trace.append(log.with { $0 })
        case "temporary":
            let allocated = Atomic<[Any]>(value: [])
            let identifier = Atomic<Int64?>(value: nil)
            watches.append(lastbCollect(manager!.allocatedTemporaryAccountId(), allocated) { value -> Any in
                _ = identifier.swap(value.int64)
                return "id"
            })
            _ = lastbWait { allocated.with { $0.count } >= 2 }
            let session = manager!.temporarySessionId
            let matches = try transaction { tx in
                tx.getRecords().filter { $0.id.int64 == identifier.with { $0 } }.map { [$0.attributes.count, $0.temporarySessionId == session] as [Any] }
            }
            trace.append([allocated.with { $0 }, matches] as [Any])
        case "seal":
            let result = try host.first(manager!.setLoginKeysSealed(step[1] as! Bool))
            trace.append([result.records, result.keptUnopened, result.loginTokens] as [Any])
        case "stored":
            trace.append(storedRecords())
        case "releasedWrite":
            let file = path + "/atomic-state"
            try FileManager.default.moveItem(atPath: file, toPath: file + ".held")
            try FileManager.default.createDirectory(atPath: file + "/occupied", withIntermediateDirectories: true)
            let id = lastbId(step[1])
            _ = try transaction { tx in
                tx.updateRecord(id) { _ in LastbRecord(id: id, attributes: [], temporarySessionId: nil) }
            }
            watches.forEach { $0.dispose() }
            watches = []
            host.drainManager(manager!)
            manager = nil
            LastbManager.sharedQueue.sync {}
            try FileManager.default.removeItem(atPath: file)
            try FileManager.default.moveItem(atPath: file + ".held", toPath: file)
            Thread.sleep(forTimeInterval: 6.0)
            LastbManager.sharedQueue.sync {}
            trace.append(storedRecords())
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return trace
}
#endif
