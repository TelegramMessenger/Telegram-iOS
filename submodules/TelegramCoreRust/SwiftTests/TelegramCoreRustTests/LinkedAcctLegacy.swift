#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias LegacyFields = [String: Any]
private typealias LegacyManager = AccountManager<TelegramAccountManagerTypes>

private func legacyNumber(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func legacyId(_ value: Any?) -> AccountRecordId {
    AccountRecordId(rawValue: legacyNumber(value))
}

private func legacyAttribute(_ value: [Any]) -> TelegramAccountRecordAttribute {
    switch value[0] as! String {
    case "sortOrder": return .sortOrder(AccountSortOrderAttribute(order: Int32(legacyNumber(value[1]))))
    default: return .loggedOut(LoggedOutAccountAttribute())
    }
}

private func legacyAttributeValue(_ value: TelegramAccountRecordAttribute) -> [Any] {
    switch value {
    case let .sortOrder(value): return ["sortOrder", value.order]
    case .loggedOut: return ["loggedOut"]
    default: return ["other"]
    }
}

private func legacyChallenge(_ value: [String]) -> PostboxAccessChallengeData {
    switch value[0] {
    case "numeric": return .numericalPassword(value: value[1])
    case "text": return .plaintextPassword(value: value[1])
    case "secured": return .secured(id: value[1], kind: .init(rawValue: value[2])!)
    default: return .none
    }
}

private func legacyChallengeValue(_ value: PostboxAccessChallengeData) -> [String] {
    switch value {
    case .none: return ["none"]
    case let .numericalPassword(value): return ["numeric", value]
    case let .plaintextPassword(value): return ["text", value]
    case let .secured(id, kind): return ["secured", id, kind.rawValue]
    }
}

private struct LegacyStoredRecord: Encodable {
    struct Identifier: Encodable {
        let rawValue: Int64
    }

    let id: Identifier
    let attributes: [Data]

    init(_ value: [Any]) throws {
        id = Identifier(rawValue: legacyNumber(value[0]))
        attributes = try (value[1] as! [[Any]]).map { try AdaptedPostboxEncoder().encode(legacyAttribute($0)) }
    }
}

private struct LegacyForeignRecord: Encodable {
    let other: Int32
}

private func legacyKey(_ value: Int64) -> ValueBoxKey {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: value)
    return key
}

private func legacySeed(_ step: LegacyFields, path: String) {
    LegacyManager.sharedQueue.sync {
        let box = SqliteValueBox(basePath: path + "/db", queue: LegacyManager.sharedQueue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in })!
        let metadata = AccountManagerMetadataTable<TelegramAccountRecordAttribute>.tableSpec(0)
        let records = AccountManagerRecordTable<TelegramAccountRecordAttribute>.tableSpec(1)
        func set(_ table: ValueBoxTable, _ key: Int64, _ data: Data) {
            box.set(table, key: legacyKey(key), value: ReadBuffer(data: data))
        }
        box.begin()
        defer { box.commit() }
        for item in step["records"] as? [[Any]] ?? [] {
            set(records, legacyNumber(item[0]), try! AdaptedPostboxEncoder().encode(try! LegacyStoredRecord(item)))
        }
        if let value = step["foreign"] {
            set(records, legacyNumber(value), try! AdaptedPostboxEncoder().encode(LegacyForeignRecord(other: 1)))
        }
        if let value = step["current"] {
            var raw = legacyNumber(value)
            set(metadata, 0, Data(bytes: &raw, count: 8))
        }
        if let value = step["auth"] as? [Any] {
            set(metadata, 1, try! AdaptedPostboxEncoder().encode(try! LegacyStoredRecord(value)))
        } else if step["auth"] is NSNull {
            box.remove(metadata, key: legacyKey(1), secure: false)
        }
        var challenge: PostboxEncoder?
        if let value = step["challenge"] as? [String] {
            let encoder = PostboxEncoder()
            legacyChallenge(value).encode(encoder)
            challenge = encoder
        }
        if let value = step["challengeVersion"] as? NSNumber {
            let encoder = PostboxEncoder()
            encoder.encodeInt32(value.int32Value, forKey: "r")
            challenge = encoder
        }
        if let challenge {
            set(metadata, 2, challenge.makeData())
        }
    }
}

private func legacyOpen(path: String, host: OfflineAccountCase) throws -> LegacyFields {
    var prepared: [Bool] = []
    let manager = LegacyManager(basePath: path, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { prepared.append($0) }, resolve: { current, _ in current }, finishInitialization: {}))
    var result = try host.first(manager.transaction { transaction -> LegacyFields in
        let records = transaction.getRecords().sorted { $0.id < $1.id }.map { [$0.id.int64, $0.attributes.map(legacyAttributeValue)] as [Any] }
        let current: Any = transaction.getCurrent().map { [$0.0.int64, $0.1.map(legacyAttributeValue)] as [Any] } ?? NSNull()
        let auth: Any = transaction.getCurrentAuth().map { [$0.id.int64, $0.attributes.map(legacyAttributeValue)] as [Any] } ?? NSNull()
        return ["records": records, "current": current, "auth": auth, "challenge": legacyChallengeValue(transaction.getAccessChallengeData())]
    })
    host.drainManager(manager)
    result["prepared"] = prepared
    var file = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path + "/atomic-state"))) as! LegacyFields
    file["records"] = (file["records"] as! [LegacyFields]).sorted { ($0["id"] as! String) < ($1["id"] as! String) }
    result["file"] = file
    return result
}

private func legacyResources(_ steps: [LegacyFields], path: String, host: OfflineAccountCase) throws -> [Any] {
    let manager = LegacyManager(basePath: path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    _ = try host.first(manager.transaction { _ in true })
    let resources = manager.resources
    func resource(_ value: Any?) -> LocalFileMediaResource {
        LocalFileMediaResource(fileId: legacyNumber(value))
    }
    func identifier(_ value: Any?) -> EngineMediaResource.Id {
        EngineMediaResource.Id(resource(value).id)
    }
    func contents(_ path: String?) -> Any {
        path.flatMap { FileManager.default.contents(atPath: $0) }.map { Array($0) as Any } ?? NSNull()
    }
    var results: [Any] = []
    for step in steps {
        var observed: Any = NSNull()
        let name = step["id"]
        switch step["op"] as! String {
        case "identifier":
            observed = identifier(name).stringRepresentation
        case "store":
            resources.storeResourceData(id: identifier(name), data: Data((step["bytes"] as! [NSNumber]).map(\.uint8Value)), synchronous: true)
        case "move":
            resources.moveResourceData(from: identifier(name), to: identifier(step["to"]), synchronous: true)
        case "paths":
            let byId = resources.completedResourceStoragePath(id: identifier(name))
            let byResource = resources.completedResourceStoragePath(resource: EngineMediaResource(resource(name)))
            observed = [contents(byId), contents(byResource), byId == byResource]
        case "data":
            let value = try host.first(resources.data(resource: EngineMediaResource(resource(name)), attemptSynchronously: true))
            observed = [value.availableSize, value.isComplete, value.isComplete ? contents(value.path) : NSNull()]
        case "status":
            switch try host.first(resources.status(resource: EngineMediaResource(resource(name)))) {
            case .Local: observed = ["local"]
            case let .Remote(progress): observed = ["remote", progress]
            case let .Fetching(isActive, progress): observed = ["fetching", isActive, progress]
            case let .Paused(progress): observed = ["paused", progress]
            }
        case "fetch":
            let completed = DispatchSemaphore(value: 0)
            let subscription = resources.fetch(reference: .standalone(resource: resource(name)), userLocation: .other, userContentType: .other).start(completed: {
                completed.signal()
            })
            let expected = step["completes"] as! Bool
            observed = completed.wait(timeout: .now() + (expected ? 30 : 0.5)) == .success
            subscription.dispose()
        default:
            observed = "unknown op"
        }
        results.append(observed)
    }
    host.drainManager(manager)
    return results
}

func observeLinkedAcctLegacy(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observed: Any = NSNull()
    try host.withAccount { account, _ in
        let path = account.basePath + "/legacy"
        switch input["scenario"] as! String {
        case "resources":
            observed = try legacyResources(input["steps"] as! [LegacyFields], path: path, host: host)
        case "kinds":
            observed = (input["values"] as! [[String]]).map { value -> [Any] in
                let challenge = legacyChallenge(value)
                return [challenge.isLockable, challenge.lockId as Any? ?? NSNull(), challenge.passcodeKind?.rawValue as Any? ?? NSNull()]
            }
        default:
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            observed = try (input["steps"] as! [LegacyFields]).map { step -> Any in
                if step["op"] as! String == "seed" {
                    legacySeed(step, path: path)
                    return NSNull()
                }
                if step["op"] as! String == "forget" {
                    try FileManager.default.removeItem(atPath: path + "/atomic-state")
                    return NSNull()
                }
                return try legacyOpen(path: path, host: host)
            }
        }
    }
    return observed
}
#endif
