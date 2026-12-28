#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private final class Z8DepEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "Z8DepEngine")
    private var seen: [(String, NetworkEngineRequest)] = []
    private var replies: [String: [Data]] = [:]

    func enqueue(_ method: String, _ data: Data) {
        lock.lock()
        replies[method, default: []].append(data)
        lock.unlock()
    }

    func matrix() -> [[Bool]] {
        lock.lock()
        let items = seen
        lock.unlock()
        return items.map { (_, req) in
            items.map { (_, other) in
                req.dependsOn?(other.metadata) ?? false
            }
        }
    }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        guard let method = request.shortMetadata.functionName else { return EmptyDisposable }
        lock.lock()
        if ["account.updateEmojiStatus", "account.updateProfile", "account.updateColor"].contains(method) {
            seen.append((method, request))
        }
        let data = replies[method]?.isEmpty == false ? replies[method]?.removeFirst() : nil
        lock.unlock()
        guard let data else { return EmptyDisposable }
        queue.async {
            let info = NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0)
            if let parsed = request.parse(data) {
                request.completed(.success(.init(result: parsed, info: info)))
            } else {
                request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "PARSE"), info: info)))
            }
        }
        return EmptyDisposable
    }
}

private func z8Await(_ label: String, _ cond: () -> Bool) throws {
    let deadline = Date().addingTimeInterval(20)
    while !cond() {
        if Date() >= deadline {
            throw NSError(domain: "Z8AcctDataContacts", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

func observeLinkedZ8AcctDataContacts(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    switch kind {
    case "depTags":
        var out: [[Bool]] = []
        try host.withAccount { harness, _ in
            let depEngine = Z8DepEngine()
            let boolTrue = Data(input["boolTrue"] as! [UInt8])
            let userEmpty = Data(input["userEmpty"] as! [UInt8])
            depEngine.enqueue("account.updateEmojiStatus", boolTrue)
            depEngine.enqueue("account.updateProfile", userEmpty)
            depEngine.enqueue("account.updateColor", boolTrue)
            depEngine.enqueue("account.updateColor", boolTrue)
            let net = Network.makeForTesting(engine: depEngine, basePath: harness.basePath, encryptionProvider: SessionContractEncryptionProvider())
            let mgr = AccountManager<TelegramAccountManagerTypes>(basePath: harness.basePath + "/z8-dep-am", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { c, _ in c }, finishInitialization: {}))
            let aux = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
            var acct: Account? = Account(accountManager: mgr, id: AccountRecordId(rawValue: 91), basePath: harness.basePath, testingEnvironment: true, postbox: harness.postbox, network: net, networkArguments: harness.networkArguments, peerId: harness.peerId, auxiliaryMethods: aux, supplementary: true, isSupportUser: false)
            defer {
                acct = nil
                host.drainManager(mgr)
            }
            try host.seedUsers([1000], in: acct!)
            let te = TelegramEngine(account: acct!)
            _ = try host.terminal(te.accountData.setEmojiStatus(file: nil, expirationDate: nil))
            _ = try host.terminal(te.accountData.updateProfile(firstName: "A", lastName: nil, about: nil))
            _ = try host.terminal(te.accountData.updateNameColorAndEmoji(nameColor: .preset(color: .blue, backgroundEmojiId: nil), profileColor: .red, profileBackgroundEmojiId: nil))
            out = depEngine.matrix()
        }
        return out
    case "simBindAndConfig":
        var out: [String: Any] = [:]
        try host.withAccount { harness, engine in
            engine.enqueue("help.getAppConfig", [.value(Data(input["appConfig"] as! [UInt8]))])
            let mgr = AccountManager<TelegramAccountManagerTypes>(basePath: harness.basePath + "/z8-sb-am", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { c, _ in c }, finishInitialization: {}))
            let net = Network.makeForTesting(engine: engine, basePath: harness.basePath, encryptionProvider: SessionContractEncryptionProvider())
            let aux = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
            var acct: Account? = Account(accountManager: mgr, id: AccountRecordId(rawValue: 92), basePath: harness.basePath, testingEnvironment: true, postbox: harness.postbox, network: net, networkArguments: harness.networkArguments, peerId: harness.peerId, auxiliaryMethods: aux, supplementary: false, isSupportUser: false)
            defer {
                acct = nil
                host.drainManager(mgr)
            }
            try host.seedUsers([1000], in: acct!)
            let te = TelegramEngine(account: acct!)
            let limitedDisp = te.accountData.simBindLimitedEvents().start()
            limitedDisp.dispose()
            let pushDone = try host.terminal(te.accountData.reportSimStatusForPush())
            let progress = try host.first(te.accountData.simBindProgress())
            let cfg = try host.first(te.accountData.refreshedAppConfiguration())
            out["pushDone"] = pushDone
            out["hasProgress"] = (progress.flow == .idle)
            out["configHash"] = cfg.hash
        }
        return out
    case "avatarUploads":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            let photoReply = Data(input["photoReply"] as! [UInt8])
            let groupUpdates = Data(input["groupUpdates"] as! [UInt8])
            let userFull = Data(input["userFull"] as! [UInt8])
            let chatFull = Data(input["chatFull"] as! [UInt8])
            engine.enqueue("photos.uploadProfilePhoto", [.value(photoReply), .value(photoReply)])
            engine.enqueue("messages.editChatPhoto", [.value(groupUpdates)])
            engine.enqueue("users.getFullUser", [.value(userFull), .value(userFull)])
            engine.enqueue("account.getConnectedBots", [.error("SKIP"), .error("SKIP")])
            engine.enqueue("messages.getFullChat", [.value(chatFull)])
            try host.seedUsers([1000], in: account)
            let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(2000))
            let group = TelegramGroup(id: groupId, title: "G", photo: [], participantCount: 2, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
            _ = try host.terminal(account.postbox.transaction { tx in
                updatePeersCustom(transaction: tx, peers: [group], update: { _, updated in updated })
            })
            let res1 = LocalFileMediaResource(fileId: 8001)
            let res2 = LocalFileMediaResource(fileId: 8002)
            let res3 = LocalFileMediaResource(fileId: 8003)
            account.postbox.mediaBox.storeResourceData(res1.id, data: Data([1, 2, 3, 4]), synchronous: true)
            account.postbox.mediaBox.storeResourceData(res2.id, data: Data([5, 6, 7, 8]), synchronous: true)
            account.postbox.mediaBox.storeResourceData(res3.id, data: Data([9, 10, 11, 12]), synchronous: true)
            let te = TelegramEngine(account: account)
            let mapped = Atomic<Int>(value: 0)
            let markup = UploadPeerPhotoMarkup.emoji(fileId: 1, backgroundColors: [0x112233])
            let s1 = try host.terminal(te.accountData.updateAccountPhoto(resource: EngineMediaResource(res1), videoResource: nil, videoStartTimestamp: nil, markup: markup, mapResourceToAvatarSizes: { _, _ in
                _ = mapped.modify { $0 + 1 }
                return .single([:])
            }))
            let s2 = try host.terminal(te.accountData.updateFallbackPhoto(resource: EngineMediaResource(res2), videoResource: nil, videoStartTimestamp: nil, markup: markup, mapResourceToAvatarSizes: { _, _ in
                _ = mapped.modify { $0 + 1 }
                return .single([:])
            }))
            let s3 = try host.terminal(te.contacts.updateContactPhoto(peerId: groupId, resource: EngineMediaResource(res3), videoResource: nil, videoStartTimestamp: nil, markup: markup, mode: .custom, mapResourceToAvatarSizes: { _, _ in
                _ = mapped.modify { $0 + 1 }
                return .single([:])
            }))
            out["done"] = [s1, s2, s3]
            out["mappedCalls"] = mapped.with { $0 }
        }
        return out
    case "importContactUpdates":
        var out: [Bool] = []
        try host.withAccount { account, engine in
            try host.seedUsers([3001, 3002], in: account)
            engine.enqueue("contacts.addContact", [
                .value(Data(input["combined"] as! [UInt8])),
                .value(Data(input["tooLong"] as! [UInt8])),
            ])
            let r1 = try host.terminal(_internal_addContactInteractively(account: account, peerId: PeerId(3001), firstName: "A", lastName: "B", phoneNumber: "+123", noteText: "", noteEntities: [], addToPrivacyExceptions: false))
            let r2 = try host.terminal(_internal_addContactInteractively(account: account, peerId: PeerId(3002), firstName: "C", lastName: "D", phoneNumber: "+456", noteText: "", noteEntities: [], addToPrivacyExceptions: false))
            out = [r1, r2]
        }
        return out
    case "deviceContactImportInfo":
        var out: [String: Any] = [:]
        let shortKey = ValueBoxKey(length: 1)
        shortKey.setInt8(0, value: 0)
        let badUtf8 = ValueBoxKey(length: 3)
        badUtf8.setInt8(0, value: 0)
        badUtf8.setUInt8(1, value: 0xff)
        badUtf8.setUInt8(2, value: 0xfe)
        let badTag = ValueBoxKey(length: 2)
        badTag.setInt8(0, value: 9)
        badTag.setUInt8(1, value: 0x31)
        out["shortNil"] = TelegramDeviceContactImportIdentifier(key: shortKey) == nil
        out["badUtf8Nil"] = TelegramDeviceContactImportIdentifier(key: badUtf8) == nil
        out["badTagNil"] = TelegramDeviceContactImportIdentifier(key: badTag) == nil
        try host.withAccount { account, _ in
            let mapCount = try host.first(account.postbox.transaction { tx -> Int in
                let key = TelegramDeviceContactImportIdentifier.phoneNumber(DeviceContactNormalizedPhoneNumber(rawValue: "+1555")).key
                tx.setDeviceContactImportInfo(key, value: TelegramPeerNotificationSettings.defaultSettings)
                let index = DeviceContactLocalIdentifierIndex()
                return index.allLocalIdentifiers(transaction: tx).count
            })
            out["nonImportedMapCount"] = mapCount
        }
        return out
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
