#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias ManagerFields = [String: Any]
private typealias TestManager = AccountManager<TelegramAccountManagerTypes>

private struct ManagerValue: Codable {
    let v: Int32
}

private struct ManagerStop: LocalizedError {
    let errorDescription: String?
}

private final class ManagerLog {
    private let lock = NSLock()
    private var entries: [Any] = []

    func add(_ entry: Any) {
        lock.lock()
        entries.append(entry)
        lock.unlock()
    }

    func take() -> [Any] {
        lock.lock()
        defer { lock.unlock() }
        let result = entries
        entries = []
        return result
    }
}

private final class ManagerPolicy {
    var resolve = "identity"
    var fixed = PostboxAccessChallengeData.none
    var prepare = false
    var finish = false
}

private final class ManagerScenario {
    let host: OfflineAccountCase
    let path: String
    var manager: TestManager?
    var labels: [Int64: String] = [:]
    var explicit = Set<Int64>()
    var watches: [String: (Disposable, ManagerLog)] = [:]
    let calls = ManagerLog()
    let policy = ManagerPolicy()
    var keys: [UInt32] = []

    init(host: OfflineAccountCase, path: String) {
        self.host = host
        self.path = path
    }

    func drain() {
        TestManager.sharedQueue.sync {}
    }

    func label(_ id: AccountRecordId) -> Any {
        labels[id.int64] ?? id.int64
    }

    func record(_ id: AccountRecordId) {
        if labels[id.int64] == nil && !explicit.contains(id.int64) {
            labels[id.int64] = "n\(labels.count + 1)"
        }
    }

    func id(_ value: Any) -> AccountRecordId {
        if let name = value as? String {
            return AccountRecordId(rawValue: labels.first(where: { $0.value == name })!.key)
        }
        let id = (value as! NSNumber).int64Value
        explicit.insert(id)
        return AccountRecordId(rawValue: id)
    }

    func order(_ id: AccountRecordId) -> (Int, Int64) {
        if let name = labels[id.int64] {
            return (1, Int64(name.dropFirst())!)
        }
        return (0, id.int64)
    }

    var challenge: AccountManagerAccessChallenge {
        let calls = self.calls
        let policy = self.policy
        return AccountManagerAccessChallenge(prepare: { fresh in
            calls.add(["prepare", fresh])
            if policy.prepare { throw ManagerStop(errorDescription: "prepare") }
        }, resolve: { current, allow in
            calls.add(["resolve", current.map(managerChallengeValue) ?? NSNull(), allow])
            switch policy.resolve {
            case "identity": return current
            case "confirm": return current ?? PostboxAccessChallengeData.none
            case "nil": return nil
            case "fixed": return policy.fixed
            default: throw ManagerStop(errorDescription: "resolve")
            }
        }, finishInitialization: {
            calls.add(["finish"])
            if policy.finish { throw ManagerStop(errorDescription: "finish") }
        })
    }
}

private func managerChallenge(_ value: Any) -> PostboxAccessChallengeData {
    let fields = value as! [String]
    switch fields[0] {
    case "numeric": return .numericalPassword(value: fields[1])
    case "text": return .plaintextPassword(value: fields[1])
    case "secured": return .secured(id: fields[1], kind: .init(rawValue: fields[2])!)
    default: return .none
    }
}

private func managerChallengeValue(_ value: PostboxAccessChallengeData) -> Any {
    switch value {
    case .none: return ["none"]
    case let .numericalPassword(value): return ["numeric", value]
    case let .plaintextPassword(value): return ["text", value]
    case let .secured(id, kind): return ["secured", id, kind.rawValue]
    }
}

private func managerBytes(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map(\.uint8Value))
}

private func managerCipher(_ name: String?) -> LoginKeyCipher? {
    guard let name else { return nil }
    let open: (Data) -> Data? = { data in
        data.first == 0xEE ? Data(data.dropFirst().map { $0 ^ 0x5A }) : nil
    }
    let seal: (Data) -> Data? = { data in
        switch name {
        case "failSeal": return nil
        case "badSeal": return Data([0x01]) + data
        default: return Data([0xEE]) + Data(data.map { $0 ^ 0x5A })
        }
    }
    return LoginKeyCipher(seal: seal, open: open)
}

private func managerBackup(_ value: Any) -> AccountBackupData? {
    guard let fields = value as? ManagerFields else { return nil }
    var extra: [Int32: AccountBackupData.DatacenterKey] = [:]
    for item in fields["extra"] as! [[Any]] {
        let id = (item[0] as! NSNumber).int32Value
        extra[id] = .init(id: id, keyId: (item[1] as! NSNumber).int64Value, key: managerBytes(item[2]))
    }
    return AccountBackupData(masterDatacenterId: (fields["dc"] as! NSNumber).int32Value, peerId: (fields["peer"] as! NSNumber).int64Value,
        masterDatacenterKey: managerBytes(fields["key"]!), masterDatacenterKeyId: (fields["keyId"] as! NSNumber).int64Value,
        notificationEncryptionKeyId: (fields["notifId"] as? [NSNumber]).map { managerBytes($0) },
        notificationEncryptionKey: (fields["notifKey"] as? [NSNumber]).map { managerBytes($0) }, additionalDatacenterKeys: extra)
}

private func managerAttribute(_ value: Any) -> TelegramAccountRecordAttribute {
    let fields = value as! [Any]
    switch fields[0] as! String {
    case "loggedOut": return .loggedOut(LoggedOutAccountAttribute())
    case "support": return .supportUserInfo(AccountSupportUserInfo())
    case "environment": return .environment(AccountEnvironmentAttribute(environment: fields[1] as! String == "test" ? .test : .production))
    case "sortOrder": return .sortOrder(AccountSortOrderAttribute(order: (fields[1] as! NSNumber).int32Value))
    default: return .backupData(AccountBackupDataAttribute(data: managerBackup(fields[1])))
    }
}

private func managerAttributeValue(_ value: TelegramAccountRecordAttribute) -> [Any] {
    switch value {
    case .loggedOut: return ["loggedOut"]
    case .supportUserInfo: return ["support"]
    case let .environment(value): return ["environment", value.environment == .test ? "test" : "production"]
    case let .sortOrder(value): return ["sortOrder", value.order]
    case let .backupData(value):
        let data: Any = value.data.map { data -> Any in
            [
                "dc": data.masterDatacenterId, "peer": data.peerId, "key": Array(data.masterDatacenterKey),
                "keyId": data.masterDatacenterKeyId,
                "notifId": data.notificationEncryptionKeyId.map { Array($0) as Any } ?? NSNull(),
                "notifKey": data.notificationEncryptionKey.map { Array($0) as Any } ?? NSNull(),
                "extra": data.additionalDatacenterKeys.sorted { $0.key < $1.key }.map { [$0.value.id, $0.value.keyId, Array($0.value.key)] as [Any] },
            ] as ManagerFields
        } ?? NSNull()
        let form: String
        switch value.stored {
        case .none: form = "memory"
        case .plain: form = "plain"
        case .sealed: form = "sealed"
        case .unreadable: form = "unreadable"
        }
        let identity: Any = value.identity.map { [$0.masterDatacenterId, $0.peerId, $0.masterDatacenterKeyId] as [Any] } ?? NSNull()
        return ["backup", data, form, identity]
    }
}

private func managerRecordValue(_ record: AccountRecord<TelegramAccountRecordAttribute>, _ scenario: ManagerScenario) -> [Any] {
    var temporary: Any = NSNull()
    if let id = record.temporarySessionId {
        temporary = id == scenario.manager?.temporarySessionId ? "current" : "other"
    }
    return [scenario.label(record.id), record.attributes.map(managerAttributeValue), temporary]
}

private func managerRecords(_ records: [AccountRecord<TelegramAccountRecordAttribute>], _ scenario: ManagerScenario) -> [Any] {
    records.sorted { scenario.order($0.id) < scenario.order($1.id) }.map { managerRecordValue($0, scenario) }
}

private func managerAuth(_ record: AuthAccountRecord<TelegramAccountRecordAttribute>?, _ scenario: ManagerScenario) -> Any {
    record.map { [scenario.label($0.id), $0.attributes.map(managerAttributeValue)] as [Any] } ?? NSNull()
}

private func managerKey(_ value: Any) -> ValueBoxKey {
    let key = ValueBoxKey(length: 4)
    key.setInt32(0, value: (value as! NSNumber).int32Value)
    return key
}

private func managerNoticeKey(_ value: Any) -> NoticeEntryKey {
    let fields = value as! [NSNumber]
    return NoticeEntryKey(namespace: managerKey(fields[0]), key: managerKey(fields[1]))
}

private func managerShared(_ entry: PreferencesEntry?) -> Any {
    entry?.get(ManagerValue.self)?.v ?? NSNull()
}

private func managerNotice(_ entry: CodableEntry?) -> Any {
    entry?.get(ManagerValue.self)?.v ?? NSNull()
}

private func managerModify(_ modifier: AccountManagerModifier<TelegramAccountManagerTypes>, _ op: ManagerFields, _ scenario: ManagerScenario) -> Any {
    let attributes = { (op["attributes"] as? [Any] ?? []).map(managerAttribute) }
    switch op["op"] as! String {
    case "create":
        let id = modifier.createRecord(attributes())
        scenario.record(id)
        return scenario.label(id)
    case "set":
        let id = scenario.id(op["id"]!)
        modifier.updateRecord(id) { _ in
            AccountRecord(id: id, attributes: attributes(), temporarySessionId: (op["session"] as? NSNumber)?.int64Value)
        }
        return NSNull()
    case "remove":
        modifier.updateRecord(scenario.id(op["id"]!)) { _ in nil }
        return NSNull()
    case "keep":
        modifier.updateRecord(scenario.id(op["id"]!)) { $0 }
        return NSNull()
    case "records": return managerRecords(modifier.getRecords(), scenario)
    case "current":
        return modifier.getCurrent().map { [scenario.label($0.0), $0.1.map(managerAttributeValue)] as [Any] } ?? NSNull()
    case "setCurrent":
        modifier.setCurrentId(scenario.id(op["id"]!))
        return NSNull()
    case "auth": return managerAuth(modifier.getCurrentAuth(), scenario)
    case "createAuth":
        let record = modifier.createAuth(attributes())
        if let record { scenario.record(record.id) }
        return managerAuth(record, scenario)
    case "removeAuth":
        modifier.removeAuth()
        return NSNull()
    case "shared": return managerShared(modifier.getSharedData(managerKey(op["key"]!)))
    case "setShared":
        modifier.updateSharedData(managerKey(op["key"]!)) { current in
            let previous = current?.get(ManagerValue.self)?.v ?? 0
            return (op["add"] as? NSNumber).flatMap { PreferencesEntry(ManagerValue(v: previous + $0.int32Value)) }
        }
        return NSNull()
    case "notice": return managerNotice(modifier.getNotice(managerNoticeKey(op["key"]!)))
    case "setNotice":
        modifier.setNotice(managerNoticeKey(op["key"]!), (op["value"] as? NSNumber).flatMap { CodableEntry(ManagerValue(v: $0.int32Value)) })
        return NSNull()
    case "clearNotices":
        modifier.clearNotices()
        return NSNull()
    case "version": return modifier.getVersion() ?? NSNull()
    case "setVersion":
        modifier.setVersion((op["value"] as! NSNumber).int32Value)
        return NSNull()
    case "tokens": return modifier.getStoredLoginTokens().map { Array($0) }
    case "setTokens":
        modifier.setStoredLoginTokens((op["value"] as! [Any]).map(managerBytes))
        return NSNull()
    case "challenge": return managerChallengeValue(modifier.getAccessChallengeData())
    case "setChallenge":
        modifier.setAccessChallengeData(managerChallenge(op["value"]!))
        return NSNull()
    default: return "unsupported"
    }
}

private func managerWatch(_ op: ManagerFields, _ manager: TestManager, _ scenario: ManagerScenario) {
    let log = ManagerLog()
    let disposable: Disposable
    switch op["kind"] as! String {
    case "records":
        disposable = manager.accountRecords().start(next: { [unowned scenario] view in
            log.add([
                "records": managerRecords(view.records, scenario),
                "current": view.currentRecord.map { scenario.label($0.id) } ?? NSNull(),
                "auth": managerAuth(view.currentAuthAccount, scenario),
            ] as ManagerFields)
        })
    case "shared":
        let keys = (op["keys"] as! [NSNumber]).map(managerKey)
        disposable = manager.sharedData(keys: Set(keys)).start(next: { view in
            log.add(keys.map { managerShared(view.entries[$0]) })
        })
    case "notice":
        disposable = manager.noticeEntry(key: managerNoticeKey(op["key"]!)).start(next: { view in
            log.add(managerNotice(view.value))
        })
    case "challenge":
        disposable = manager.accessChallengeData().start(next: { view in
            log.add(managerChallengeValue(view.data))
        })
    default:
        disposable = manager.currentAccountRecord(allocateIfNotExists: op["allocate"] as! Bool).start(next: { [unowned scenario] value in
            if let value {
                scenario.record(value.0)
                log.add([scenario.label(value.0), value.1.map(managerAttributeValue)] as [Any])
            } else {
                log.add(NSNull())
            }
        })
    }
    scenario.watches[op["name"] as! String] = (disposable, log)
    scenario.drain()
}

private func managerEncryption(_ force: Bool?, key: UInt8 = 3) -> ValueBoxEncryptionParameters? {
    force.map { force in
        ValueBoxEncryptionParameters(forceEncryptionIfNoSet: force, key: .init(data: Data(repeating: key, count: 32))!, salt: .init(data: Data(repeating: 4, count: 16))!)
    }
}

private func managerStep(_ op: ManagerFields, _ scenario: ManagerScenario) throws -> Any {
    let path = scenario.path
    let file = (op["file"] as? String).map { "\(path)/\($0)" } ?? path
    let flag = { (name: String) -> Bool in op[name] as? Bool ?? false }
    switch op["op"] as! String {
    case "open":
        let manager = TestManager(basePath: path, isTemporary: flag("temporary"), isReadOnly: flag("readOnly"), useCaches: flag("caches"),
            removeDatabaseOnError: op["remove"] as? Bool ?? true, accessChallenge: scenario.challenge,
            encryptionParameters: managerEncryption(op["encrypted"] as? Bool), loginKeyCipher: managerCipher(op["cipher"] as? String),
            sealsLoginKeys: flag("seals"))
        scenario.manager = manager
        scenario.drain()
        return NSNull()
    case "openReadOnly":
        scenario.manager = TestManager.openReadOnly(basePath: path, useCaches: false, removeDatabaseOnError: flag("remove"), accessChallenge: scenario.challenge,
            encryptionParameters: managerEncryption(op["encrypted"] as? Bool, key: (op["key"] as? NSNumber)?.uint8Value ?? 3))
        scenario.drain()
        return scenario.manager != nil
    case "close":
        if let manager = scenario.manager { scenario.host.drainManager(manager) }
        scenario.manager = nil
        scenario.drain()
        return NSNull()
    case "tx":
        let ops = op["ops"] as! [ManagerFields]
        return try scenario.host.first(scenario.manager!.transaction { modifier in
            ops.map { managerModify(modifier, $0, scenario) }
        })
    case "watch":
        managerWatch(op, scenario.manager!, scenario)
        return NSNull()
    case "unwatch":
        scenario.watches[op["name"] as! String]!.0.dispose()
        scenario.drain()
        return NSNull()
    case "log":
        scenario.drain()
        return scenario.watches[op["name"] as! String]!.1.take()
    case "calls":
        return scenario.calls.take()
    case "policy":
        scenario.policy.resolve = op["resolve"] as? String ?? "identity"
        if let value = op["value"] { scenario.policy.fixed = managerChallenge(value) }
        scenario.policy.prepare = flag("prepare")
        scenario.policy.finish = flag("finish")
        return NSNull()
    case "sync":
        let view = scenario.manager!._internalAccountRecordsSync()
        return [managerRecords(view.records, scenario), view.currentRecord.map { scenario.label($0.id) } ?? NSNull()] as [Any]
    case "temporary":
        let id = try scenario.host.first(scenario.manager!.allocatedTemporaryAccountId())
        scenario.record(id)
        return scenario.label(id)
    case "release":
        scenario.manager!.releaseMemory()
        scenario.drain()
        return NSNull()
    case "stored":
        guard let value = TestManager.getCurrentRecords(basePath: path) else { return NSNull() }
        return [
            "records": managerRecords(value.records, scenario),
            "ascending": value.records.map(\.id) == value.records.map(\.id).sorted(),
            "current": value.currentId.map(scenario.label) ?? NSNull(),
        ] as ManagerFields
    case "seal":
        let result = try scenario.host.first(scenario.manager!.setLoginKeysSealed(flag("value")))
        return [result.records, result.keptUnopened, result.loginTokens] as [Any]
    case "write":
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let data = (op["utf8"] as? String).map { Data($0.utf8) } ?? managerBytes(op["bytes"]!)
        try data.write(to: URL(fileURLWithPath: file))
        return NSNull()
    case "read":
        guard let data = FileManager.default.contents(atPath: file) else { return NSNull() }
        return (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) ?? Array(data)
    case "exists": return FileManager.default.fileExists(atPath: file)
    case "removeFile":
        try FileManager.default.removeItem(atPath: file)
        return NSNull()
    case "block":
        try? FileManager.default.moveItem(atPath: file, toPath: file + ".held")
        try FileManager.default.createDirectory(atPath: file + "/occupied", withIntermediateDirectories: true)
        return NSNull()
    case "unblock":
        try FileManager.default.removeItem(atPath: file)
        try? FileManager.default.moveItem(atPath: file + ".held", toPath: file)
        return NSNull()
    case "chmod":
        try FileManager.default.setAttributes([.posixPermissions: (op["mode"] as! NSNumber).intValue], ofItemAtPath: path)
        return NSNull()
    case "waitStored":
        let count = (op["records"] as! NSNumber).intValue
        let deadline = Date().addingTimeInterval(30)
        while TestManager.getCurrentRecords(basePath: path)?.records.count != count {
            guard Date() < deadline else { throw ManagerStop(errorDescription: "state file not rewritten") }
            Thread.sleep(forTimeInterval: 0.05)
        }
        scenario.drain()
        return NSNull()
    case "sleep":
        Thread.sleep(forTimeInterval: (op["ms"] as! NSNumber).doubleValue / 1000.0)
        scenario.drain()
        return NSNull()
    case "params":
        let result = AccountManagerImpl<TelegramAccountManagerTypes>.databaseOpenParameters(isTemporary: flag("temporary"), isReadOnly: flag("readOnly"),
            removeDatabaseOnError: flag("remove"), encryptionParameters: managerEncryption(op["encrypted"] as? Bool))
        return [
            result.database.map { $0.forceEncryptionIfNoSet as Any } ?? NSNull(),
            result.guardDatabase.map { $0.forceEncryptionIfNoSet as Any } ?? NSNull(),
            result.guardRemoveDatabaseOnError,
        ] as [Any]
    case "media":
        let box = scenario.manager!.mediaBox
        var same: Any = NSNull()
        if let key = box.encryptionKeyProvider?() {
            scenario.keys.append(key.id)
            same = scenario.keys.first == key.id
        }
        return ["configured": box.isEncryptionConfigured, "writes": box.encryptWrites, "sameKey": same] as ManagerFields
    case "mediaDefault":
        MediaBox.encryptsNewMediaByDefault = flag("value")
        return NSNull()
    case "migrationTest":
        let legacy = managerChallenge(op["legacy"]!)
        let mode = op["mode"] as! String
        let done = XCTestExpectation(description: "migration")
        let result = Atomic<String>(value: "")
        let subscription = scenario.manager!._internalTestPasscodeMigration(legacy, prepare: { commit in
            if mode == "throw" { throw ManagerStop(errorDescription: "stopped before commit") }
            return try commit()
        }, crash: {
            throw ManagerStop(errorDescription: "crash point")
        }).start(error: { error in
            _ = result.swap(error.localizedDescription)
            done.fulfill()
        })
        defer { subscription.dispose() }
        guard XCTWaiter.wait(for: [done], timeout: 30) == .completed else { return "timeout" }
        return result.with { $0 }
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedAcctManager(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("acct-manager-\(UUID().uuidString)")
    let scenario = ManagerScenario(host: host, path: root.appendingPathComponent("accounts").path)
    let mediaDefault = MediaBox.encryptsNewMediaByDefault
    defer {
        scenario.watches.values.forEach { $0.0.dispose() }
        if let manager = scenario.manager { host.drainManager(manager) }
        scenario.manager = nil
        scenario.drain()
        MediaBox.encryptsNewMediaByDefault = mediaDefault
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scenario.path)
        try? FileManager.default.removeItem(at: root)
    }
    return try (input["steps"] as! [ManagerFields]).map { try managerStep($0, scenario) }
}
#endif
