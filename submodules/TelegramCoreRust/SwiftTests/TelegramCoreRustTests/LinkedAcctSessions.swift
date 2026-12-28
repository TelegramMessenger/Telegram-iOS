#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias SessionsManager = AccountManager<TelegramAccountManagerTypes>
private typealias SessionsFields = [String: Any]

private final class BlockedDiscoveryProtocol: URLProtocol {
    static let registered: Bool = URLProtocol.registerClass(BlockedDiscoveryProtocol.self)
    static let hosts = Atomic<[String]>(value: [])

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "dns.google.com"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        _ = BlockedDiscoveryProtocol.hosts.modify { $0 + [request.url?.host ?? ""] }
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

private struct SessionsError: Error {
    let message: String
}

private func field<T>(_ value: SessionsFields, _ key: String) throws -> T {
    guard let result = value[key] as? T else { throw SessionsError(message: "missing \(key)") }
    return result
}

private func number(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func bytes(_ value: Any?) -> Data {
    Data((value as? [NSNumber] ?? []).map(\.uint8Value))
}

private func filled(_ byte: Any?, _ count: Int) -> Data {
    Data(repeating: UInt8(number(byte) ?? 0), count: count)
}

private func orNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private final class SessionsContext {
    let host: OfflineAccountCase
    let directory: URL
    let engine = ScriptedEngine()
    let arguments: NetworkInitializationArguments
    let auxiliary: AccountAuxiliaryMethods
    let manager: SessionsManager
    var held: [String: AccountResult] = [:]
    var subscriptions: [String: Disposable] = [:]
    var logs: [String: Atomic<[AccountResult?]>] = [:]
    var authLabel: AccountRecordId?
    var managers: [String: AccountStateManager] = [:]
    var events: [String: Atomic<[String]>] = [:]

    var rootPath: String { directory.appendingPathComponent("root").path }

    init(host: OfflineAccountCase) throws {
        _ = contractLogger
        _ = BlockedDiscoveryProtocol.registered
        initializeAccountManagement()
        self.host = host
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("linked-sessions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("root"), withIntermediateDirectories: true)
        arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: SessionContractEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
        auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        manager = SessionsManager(basePath: directory.appendingPathComponent("metadata").path, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    }

    func encryption(_ other: Bool) throws -> ValueBoxEncryptionParameters {
        ValueBoxEncryptionParameters(forceEncryptionIfNoSet: other, key: try XCTUnwrap(.init(data: Data(repeating: other ? 7 : 0, count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
    }

    func close() {
        for subscription in subscriptions.values { subscription.dispose() }
        subscriptions = [:]
        let postboxes = (held.values.compactMap(postbox) + logs.values.flatMap { $0.with { $0 }.compactMap { $0.flatMap(postbox) } })
        held = [:]
        logs = [:]
        let standalone = managers.values.map(\.postbox)
        managers = [:]
        for postbox in standalone { drain(postbox) }
        host.drainManager(manager)
        for postbox in postboxes { drain(postbox) }
        Thread.sleep(forTimeInterval: 0.05)
        try? FileManager.default.removeItem(at: directory)
    }

    func drain(_ postbox: Postbox) {
        _ = try? host.first(postbox.transaction { _ in true })
        _ = try? host.first(postbox.mediaBox.storageBox.all())
        _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
        postbox.mediaBox.dataQueue.sync {}
        Postbox.sharedQueue.sync {}
    }

    func postbox(_ result: AccountResult) -> Postbox? {
        switch result {
        case let .authorized(account): return account.postbox
        case let .unauthorized(account): return account.postbox
        case .upgrading: return nil
        }
    }

    func wait(_ label: String, _ condition: () throws -> Bool) throws {
        let deadline = Date().addingTimeInterval(30)
        while try !condition() {
            guard Date() < deadline else { throw SessionsError(message: "timed out waiting for \(label)") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    func keys(_ network: Network) -> [Any] {
        (1 ... 5).compactMap { id -> [Any]? in
            guard let info = network.context.authInfoForDatacenter(withId: id, selector: .persistent), let key = info.authKey else { return nil }
            return [id, info.authKeyId, key.count, Int(key.first ?? 0), info.validUntilTimestamp]
        }
    }

    func timers(_ network: Network) -> Any {
        orNull(Mirror(reflecting: network).children.first { $0.label == "useRequestTimeoutTimers" }?.value as? Bool)
    }

    func describe(_ result: AccountResult?) throws -> Any {
        guard let result else { return NSNull() }
        switch result {
        case let .upgrading(progress):
            return ["kind": "upgrading", "progress": Double(progress)]
        case let .unauthorized(account):
            let state = try host.first(account.postbox.transaction { transaction -> String in
                transaction.getState().map { String(describing: type(of: $0)) } ?? "none"
            })
            let auth = account.id == authLabel
            return [
                "kind": "unauthorized", "id": label(account.id), "dc": Int(account.masterDatacenterId), "testing": account.testingEnvironment,
                "path": auth && relative(account.basePath) == accountRecordIdPathName(account.id) ? "auth" : relative(account.basePath), "keys": keys(account.network), "timers": timers(account.network), "state": state
            ] as SessionsFields
        case let .authorized(account):
            let stored = try host.first(account.postbox.transaction { transaction -> SessionsFields in
                let state = transaction.getState() as? AuthorizedAccountState
                return ["peer": orNull(state.map { $0.peerId.id._internalGetInt64Value() }), "dc": orNull(state.map { Int($0.masterDatacenterId) }), "keychain": false]
            })
            var authorized = stored
            authorized["keychain"] = account.postbox.keychainEntryForKey("persistent:datacenterAuthInfoById") != nil
            return [
                "kind": "authorized", "id": account.id.int64, "peer": account.peerId.id._internalGetInt64Value(), "dc": account.network.datacenterId,
                "testing": account.testingEnvironment, "support": account.isSupportUser, "supplementary": account.supplementary,
                "path": relative(account.basePath), "keys": keys(account.network), "timers": timers(account.network), "stored": authorized
            ] as SessionsFields
        }
    }

    func relative(_ path: String) -> String {
        path.hasPrefix(rootPath + "/") ? String(path.dropFirst(rootPath.count + 1)) : path
    }

    func attribute(_ value: [Any]) throws -> TelegramAccountRecordAttribute {
        switch value.first as? String {
        case "loggedOut": return .loggedOut(LoggedOutAccountAttribute())
        case "support": return .supportUserInfo(AccountSupportUserInfo())
        case "environment": return .environment(AccountEnvironmentAttribute(environment: value[1] as? String == "test" ? .test : .production))
        case "sortOrder": return .sortOrder(AccountSortOrderAttribute(order: Int32(number(value[1]) ?? 0)))
        case "backup": return .backupData(AccountBackupDataAttribute(data: nil))
        default: throw SessionsError(message: "attribute")
        }
    }

    func attributeValue(_ attribute: TelegramAccountRecordAttribute) -> [Any] {
        switch attribute {
        case .loggedOut: return ["loggedOut"]
        case .supportUserInfo: return ["support"]
        case let .environment(value): return ["environment", value.environment == .test ? "test" : "production"]
        case let .sortOrder(value): return ["sortOrder", value.order]
        case let .backupData(value): return ["backup", orNull(value.data.map { [Int64($0.masterDatacenterId), $0.peerId] })]
        }
    }

    func label(_ id: AccountRecordId) -> Any {
        id == authLabel ? "auth" : id.int64
    }

    func records() throws -> Any {
        let session = manager.temporarySessionId
        return try host.first(manager.transaction { transaction -> SessionsFields in
            let records = transaction.getRecords().sorted { $0.id.int64 < $1.id.int64 }.map { record -> [Any] in
                [self.label(record.id), record.attributes.map(self.attributeValue), orNull(record.temporarySessionId.map { $0 == session ? "current" : "stale" })]
            }
            return ["records": records, "current": orNull(transaction.getCurrent().map { self.label($0.0) }), "auth": orNull(transaction.getCurrentAuth().map { self.label($0.id) })]
        })
    }

    func open(_ step: SessionsFields) throws -> AccountResult {
        let id = try step["auth"] as? Bool == true ? XCTUnwrap(authLabel) : AccountRecordId(rawValue: XCTUnwrap(number(step["id"])))
        let backup = (step["backup"] as? SessionsFields).map { backup -> AccountBackupData in
            let extra = (backup["extra"] as? [[Any]] ?? []).map { entry -> (Int32, AccountBackupData.DatacenterKey) in
                let dc = Int32(number(entry[0]) ?? 0)
                return (dc, AccountBackupData.DatacenterKey(id: dc, keyId: number(entry[1]) ?? 0, key: filled(entry[2], 256)))
            }
            return AccountBackupData(masterDatacenterId: Int32(number(backup["dc"]) ?? 0), peerId: number(backup["peer"]) ?? 0, masterDatacenterKey: filled(backup["key"], 256), masterDatacenterKeyId: number(backup["keyId"]) ?? 0, notificationEncryptionKeyId: nil, notificationEncryptionKey: nil, additionalDatacenterKeys: Dictionary(uniqueKeysWithValues: extra))
        }
        return try host.first(accountWithId(accountManager: manager, networkArguments: arguments, id: id, encryptionParameters: try encryption(false), supplementary: step["supplementary"] as? Bool ?? true, isSupportUser: step["support"] as? Bool ?? false, rootPath: rootPath, beginWithTestingEnvironment: step["testing"] as? Bool ?? false, backupData: backup, auxiliaryMethods: auxiliary, encryptsDatabase: step["encrypts"] as? Bool ?? false))
    }

    func seed(_ step: SessionsFields) throws {
        let id = AccountRecordId(rawValue: try XCTUnwrap(number(step["id"])))
        let path = "\(rootPath)/\(accountRecordIdPathName(id))/postbox"
        let parameters = try encryption(step["otherKey"] as? Bool ?? false)
        var postbox: Postbox? = try host.first(openPostbox(basePath: path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: parameters, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: false, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: true)
        |> mapToSignal { result -> Signal<Postbox, NoError> in
            if case let .postbox(postbox) = result { return .single(postbox) }
            return .complete()
        })
        try write(step, to: try XCTUnwrap(postbox))
        drain(try XCTUnwrap(postbox))
        postbox = nil
        Postbox.sharedQueue.sync {}
    }

    func write(_ step: SessionsFields, to postbox: Postbox) throws {
        let kind = step["state"] as? String
        let dc = Int32(number(step["dc"]) ?? 0)
        let testing = step["testing"] as? Bool ?? false
        let peer = number(step["peer"])
        let phone = step["phone"] as? String
        let config = step["config"] as? [String]
        _ = try host.first(postbox.transaction { transaction -> Bool in
            if kind == "authorized", let peer {
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: testing, masterDatacenterId: dc, peerId: PeerId(peer), state: nil, invalidatedChannels: []))
                let user = TelegramUser(id: PeerId(peer), accessHash: .personal(1), firstName: "Fixture", lastName: nil, username: nil, phone: phone, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
            } else if kind == "unauthorized" {
                transaction.setState(UnauthorizedAccountState(isTestingEnvironment: testing, masterDatacenterId: dc, contents: .empty))
            }
            if let config {
                let data = JSON.dictionary(Dictionary(uniqueKeysWithValues: config.map { ($0, JSON.number(1)) }))
                transaction.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(AppConfiguration(data: data, hash: 0)))
            }
            return true
        })
    }

    func login(_ name: String) throws -> UnauthorizedAccount {
        guard case let .unauthorized(account)? = held[name] else { throw SessionsError(message: "not unauthorized") }
        return account
    }

    func network(_ name: String) throws -> Network {
        if case let .authorized(account)? = held[name] {
            return account.network
        }
        return try login(name).network
    }

    func state(_ account: UnauthorizedAccount) throws -> SessionsFields {
        let testing = account.testingEnvironment
        return try host.first(account.postbox.transaction { transaction -> SessionsFields in
            var result: SessionsFields = ["contactSync": orNull(transaction.getPreferencesEntry(key: PreferencesKeys.contactsSettings)?.get(ContactsSettings.self)?.synchronizeContacts)]
            if let state = transaction.getState() as? AuthorizedAccountState {
                result["kind"] = "authorized"
                result["peer"] = state.peerId.id._internalGetInt64Value()
                result["dc"] = Int(state.masterDatacenterId)
                result["testing"] = state.isTestingEnvironment
            } else if let state = transaction.getState() as? UnauthorizedAccountState {
                result["dc"] = Int(state.masterDatacenterId)
                result["testing"] = state.isTestingEnvironment
                switch state.contents {
                case .empty:
                    result["kind"] = "empty"
                case let .payment(number, hash, _, _, _, _, sync):
                    result["kind"] = "payment"
                    result["value"] = [number, hash, sync] as [Any]
                case let .confirmationCodeEntry(number, type, hash, timeout, next, sync, previous, usePrevious):
                    result["kind"] = "confirmation"
                    result["value"] = [number, String(describing: type), hash, orNull(timeout), orNull(next.map { String(describing: $0) }), sync, previous == nil, usePrevious] as [Any]
                case let .signUp(number, hash, first, last, terms, sync, sim):
                    result["kind"] = "signUp"
                    result["value"] = [number, hash, first, last, orNull(terms.map { [$0.id, $0.text, orNull($0.ageConfirmation)] as [Any] }), sync, sim] as [Any]
                default:
                    result["kind"] = "other"
                }
            } else {
                result["kind"] = "none"
                result["testing"] = testing
            }
            return result
        })
    }

    func step(_ step: SessionsFields) throws -> Any {
        let name = step["name"] as? String ?? ""
        switch try field(step, "op") as String {
        case "seed":
            try seed(step)
        case "open":
            let result = try open(step)
            held[name] = result
            return try describe(result)
        case "release":
            if let result = held.removeValue(forKey: name), let postbox = postbox(result) {
                drain(postbox)
            }
        case "set":
            let records: [SessionsFields] = try field(step, "records")
            let session = manager.temporarySessionId
            let current = number(step["current"])
            let parsed = try records.map { record -> AccountRecord<TelegramAccountRecordAttribute> in
                let attributes = try (record["attributes"] as? [[Any]] ?? []).map(attribute)
                let temporary = (record["session"] as? String).map { $0 == "current" ? session : session &+ 1 }
                return AccountRecord(id: AccountRecordId(rawValue: try XCTUnwrap(number(record["id"]))), attributes: attributes, temporarySessionId: temporary)
            }
            _ = try host.first(manager.transaction { transaction -> Bool in
                for record in parsed {
                    transaction.updateRecord(record.id, { _ in record })
                }
                if let current {
                    transaction.setCurrentId(AccountRecordId(rawValue: current))
                }
                return true
            })
        case "createAuth":
            authLabel = try host.first(manager.transaction { $0.createAuth([])?.id })
        case "records":
            return try records()
        case "current":
            let log = Atomic<[AccountResult?]>(value: [])
            logs[name] = log
            subscriptions[name] = currentAccount(allocateIfNotExists: try field(step, "allocate"), networkArguments: arguments, supplementary: true, manager: manager, rootPath: rootPath, auxiliaryMethods: auxiliary, encryptionParameters: try encryption(false)).start(next: { value in
                _ = log.modify { $0 + [value] }
            })
        case "log":
            let log = try XCTUnwrap(logs[name])
            let count = Int(try XCTUnwrap(number(step["count"])))
            try wait("\(count) account values") { log.with { $0.count } >= count }
            Thread.sleep(forTimeInterval: 0.1)
            return try log.with { $0 }.map { value -> Any in
                if case let .authorized(account)? = value {
                    return ["kind": "authorized", "new": account.id.int64 != 0, "dc": account.network.datacenterId, "peer": account.peerId.id._internalGetInt64Value(), "testing": account.testingEnvironment, "support": account.isSupportUser] as SessionsFields
                }
                if case let .unauthorized(account)? = value {
                    return ["kind": "unauthorized", "dc": account.network.datacenterId, "testing": account.testingEnvironment] as SessionsFields
                }
                return try describe(value)
            }
        case "state":
            let log = try XCTUnwrap(logs[name])
            let latest = try XCTUnwrap(log.with { $0.last ?? nil })
            try write(step, to: try XCTUnwrap(postbox(latest)))
        case "stop":
            subscriptions.removeValue(forKey: name)?.dispose()
        case "logout":
            return try host.terminal(logoutFromAccount(id: AccountRecordId(rawValue: try XCTUnwrap(number(step["id"]))), accountManager: manager, alreadyLoggedOutRemotely: try field(step, "remote")))
        case "cleanup":
            subscriptions[name] = managedCleanupAccounts(networkArguments: arguments, accountManager: manager, rootPath: rootPath, auxiliaryMethods: auxiliary, encryptionParameters: try encryption(false)).start()
        case "waitRecord":
            let id = AccountRecordId(rawValue: try XCTUnwrap(number(step["gone"])))
            try wait("record removal") { try host.first(manager.transaction { transaction in !transaction.getRecords().contains { $0.id == id } }) }
        case "reply":
            let replies = (step["replies"] as? [Any] ?? []).map { value -> ScriptedEngine.Reply in
                if let text = value as? String { return .error(text) }
                return .value(bytes(value))
            }
            engine.enqueue(try field(step, "method"), replies)
        case "waitRequests":
            let method: String = try field(step, "method")
            let count = Int(try XCTUnwrap(number(step["count"])))
            try wait("\(method) requests") { engine.payloads(method).count >= count }
            return engine.payloads(method).map { [UInt8]($0) }
        case "requests":
            return engine.payloads(try field(step, "method")).count
        case "pause":
            Thread.sleep(forTimeInterval: 0.3)
        case "tokens":
            return try host.first(manager.transaction { transaction in transaction.getStoredLoginTokens().map { [UInt8]($0) } })
        case "mkdir":
            let relative: String = step["auth"] as? Bool == true ? accountRecordIdPathName(try XCTUnwrap(authLabel)) : try field(step, "path")
            try FileManager.default.createDirectory(at: directory.appendingPathComponent(relative.hasPrefix("group") ? relative : "root/" + relative), withIntermediateDirectories: true)
        case "touch":
            let path: String = try field(step, "path")
            XCTAssertTrue(FileManager.default.createFile(atPath: directory.appendingPathComponent(path).path, contents: Data([1])))
        case "list":
            let path = directory.appendingPathComponent(try field(step, "path") as String).path
            let authName = authLabel.map(accountRecordIdPathName)
            return ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).map { $0 == authName ? "auth" : $0 }.sorted()
        case "waitGone":
            let paths: [String] = try field(step, "paths")
            try wait("removal of \(paths)") { paths.allSatisfy { !FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) } }
        case "removeUnused":
            return try host.terminal(removeUnusedAccountDirectories(accountManager: manager, rootPath: rootPath + (step["suffix"] as? String ?? ""), currentTemporarySessionId: manager.temporarySessionId) |> map { _ -> Void in })
        case "upgrade":
            let group = directory.appendingPathComponent("group").path
            let target = rootPathForBasePath(group)
            performAppGroupUpgrades(appGroupPath: group, rootPath: target)
            let paths: [String] = try field(step, "gone")
            try wait("upgrade removal") { paths.allSatisfy { !FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) } && FileManager.default.fileExists(atPath: target) }
            let excluded = try URL(fileURLWithPath: target).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
            return ["root": String(target.dropFirst(directory.path.count + 1)), "excluded": orNull(excluded)] as SessionsFields
        case "upgradeUnusable":
            let group = directory.appendingPathComponent("group").path
            performAppGroupUpgrades(appGroupPath: group, rootPath: rootPathForBasePath(group))
            Thread.sleep(forTimeInterval: 0.2)
        case "watchAuth":
            let account = try login(name)
            let log = Atomic<[String]>(value: [])
            events[name] = log
            subscriptions[name + ".token"] = account.updateLoginTokenEvents.start(next: { _ = log.modify { $0 + ["loginToken"] } })
            subscriptions[name + ".service"] = account.serviceNotificationEvents.start(next: { text in _ = log.modify { $0 + ["service:" + text] } })
        case "authEvents":
            let log = try XCTUnwrap(events[name])
            let count = Int(try XCTUnwrap(number(step["count"])))
            try wait("\(count) events") { log.with { $0.count } >= count }
            Thread.sleep(forTimeInterval: 0.05)
            return log.with { $0 }
        case "updates":
            let parsed = try XCTUnwrap(Api.parse(TelegramApi.Buffer(data: bytes(step["bytes"]))) as? Api.Updates)
            try login(name).stateManager.addUpdates(parsed)
        case "contents":
            let account = try login(name)
            let dc = account.masterDatacenterId
            let testing = account.testingEnvironment
            let phone: String = try field(step, "number")
            let sync: Bool = try field(step, "sync")
            _ = try host.terminal(account.postbox.transaction { transaction -> Void in
                transaction.setState(UnauthorizedAccountState(isTestingEnvironment: testing, masterDatacenterId: dc, contents: .payment(number: phone, codeHash: "pay-hash", storeProduct: "product", premiumDays: 7, supportEmailAddress: "a@b", supportEmailSubject: "s", syncContacts: sync)))
            })
        case "loginState":
            return try state(login(name))
        case "awaitLoginState":
            let account = try login(name)
            let kind: String = try field(step, "kind")
            try wait("state \(kind)") { try state(account)["kind"] as? String == kind }
            return try state(account)
        case "master":
            try login(name).shouldBeServiceTaskMaster.set(.single(try field(step, "value") as String == "always" ? .always : .never))
        case "keepConnection":
            let network = try network(name)
            let expected: Bool = try field(step, "until")
            try wait("keep connection") { try host.first(network.shouldKeepConnection.get()) == expected }
            return expected
        case "putKey":
            let dc = Int(try XCTUnwrap(number(step["dc"])))
            let keyId = try XCTUnwrap(number(step["keyId"]))
            try network(name).context.updateAuthInfoForDatacenter(withId: dc, authInfo: MTDatacenterAuthInfo(authKey: filled(step["key"], 256), authKeyId: keyId, validUntilTimestamp: Int32.max, saltSet: [], authKeyAttributes: [:]), selector: .persistent)
        case "unknownKey":
            let dc = Int(try XCTUnwrap(number(step["dc"])))
            try login(name).network.permanentKeyUnknown?(dc, try XCTUnwrap(number(step["keyId"])))
        case "keys":
            return keys(try network(name))
        case "language":
            return orNull(try network(name).context.apiEnvironment.langPackCode)
        case "localize":
            let code: String = try field(step, "code")
            _ = try host.terminal(manager.transaction { transaction -> Void in
                transaction.updateSharedData(SharedDataKeys.localizationSettings, { _ in
                    PreferencesEntry(LocalizationSettings(primaryComponent: LocalizationComponent(languageCode: code, localizedName: code, localization: Localization(version: 0, entries: []), customPluralizationCode: nil), secondaryComponent: nil))
                })
            })
        case "probeOtherKey":
            let id = AccountRecordId(rawValue: try XCTUnwrap(number(step["id"])))
            let path = "\(rootPath)/\(accountRecordIdPathName(id))/postbox"
            let opened = try host.first(openPostbox(basePath: path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: try encryption(true).withForceEncryptionIfNoSet(false), timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: false, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
            |> filter { result in
                if case .upgrading = result { return false }
                return true
            })
            if case let .postbox(postbox) = opened {
                drain(postbox)
                return "opens"
            }
            return "locked"
        case "decodeAttribute":
            let decoded = try AdaptedPostboxDecoder().decode(TelegramAccountRecordAttribute.self, from: bytes(step["bytes"]))
            return attributeValue(decoded)
        case "roundTrip":
            let values: [[Any]] = try field(step, "attributes")
            return try values.map { value -> SessionsFields in
                let original = try attribute(value)
                let data = try AdaptedPostboxEncoder().encode(original)
                let decoded = try AdaptedPostboxDecoder().decode(TelegramAccountRecordAttribute.self, from: data)
                return ["bytes": [UInt8](data), "value": attributeValue(decoded), "equal": original.isEqual(to: decoded)]
            }
        case "discovery":
            let count = Int(try XCTUnwrap(number(step["count"])))
            try wait("discovery requests") { BlockedDiscoveryProtocol.hosts.with { $0.count } >= count }
            return BlockedDiscoveryProtocol.hosts.with { $0 }
        case "changeDc":
            guard case let .unauthorized(account)? = held[name] else { throw SessionsError(message: "not unauthorized") }
            let dc = Int32(try XCTUnwrap(number(step["dc"])))
            let changed = try host.first(account.changedMasterDatacenterId(accountManager: manager, masterDatacenterId: dc))
            let same = changed === account
            held[name] = .unauthorized(changed)
            return ["same": same, "account": try describe(.unauthorized(changed))] as SessionsFields
        case "keychain":
            let keychain = try XCTUnwrap(try network(name).context.keychain)
            switch try field(step, "action") as String {
            case "set":
                keychain.setObject(NSNumber(value: try XCTUnwrap(number(step["value"]))), forKey: "key", group: "linked")
            case "remove":
                keychain.removeObject(forKey: "key", group: "linked")
            default:
                break
            }
            let stored = try XCTUnwrap(held[name].flatMap(postbox))
            drain(stored)
            return [orNull(keychain.number(forKey: "key", group: "linked")?.int64Value), stored.keychainEntryForKey("linked:key") != nil]
        case "standalone":
            let variant = number(step["variant"]).flatMap { LeanSyncCoreVariant(rawValue: Int32($0)) }
            let custom = AccountAuxiliaryMethods(fetchResource: { _, resource, _, _ in
                (resource as? LocalFileMediaResource)?.fileId == 1 ? .single(.resourceSizeUpdated(7)) : nil
            }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
            let result = try host.first(standaloneStateManager(accountManager: manager, networkArguments: arguments, id: AccountRecordId(rawValue: try XCTUnwrap(number(step["id"]))), encryptionParameters: try encryption(false), rootPath: rootPath, auxiliaryMethods: custom, syncCoreVariant: variant))
            guard let result else {
                managers[name] = nil
                return NSNull()
            }
            managers[name] = result
            return ["peer": result.accountPeerId.id._internalGetInt64Value(), "dc": result.network.datacenterId, "timers": timers(result.network)] as SessionsFields
        case "standaloneFetch":
            let fetch = try XCTUnwrap(try XCTUnwrap(managers[name]).postbox.mediaBox.fetchResource)
            let resource: MediaResource
            switch try field(step, "kind") as String {
            case "custom": resource = LocalFileMediaResource(fileId: 1)
            case "unknown": resource = LocalFileMediaResource(fileId: 2)
            default: resource = CloudDocumentMediaResource(datacenterId: 2, fileId: 5, accessHash: 6, size: 100, fileReference: Data([1]), fileName: nil)
            }
            let value = Atomic<String?>(value: nil)
            let subscription = fetch(resource, .single([(0 ..< 100, .default)]), nil).start(next: { next in
                switch next {
                case let .resourceSizeUpdated(size): _ = value.swap("size \(size)")
                case .dataPart: _ = value.swap("dataPart")
                default: _ = value.swap("other")
                }
            })
            defer { subscription.dispose() }
            if try field(step, "expect") {
                try wait("resource value") { value.with { $0 } != nil }
            } else {
                Thread.sleep(forTimeInterval: 0.3)
            }
            return value.with { $0 } ?? "silent"
        default:
            throw SessionsError(message: "op")
        }
        return NSNull()
    }
}

func observeLinkedAcctSessions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let context = try SessionsContext(host: host)
    defer { context.close() }
    let steps: [SessionsFields] = try field(input, "steps")
    return try steps.enumerated().map { index, step -> Any in
        do {
            return try context.step(step)
        } catch {
            throw SessionsError(message: "step \(index): \(error)")
        }
    }
}
#endif
