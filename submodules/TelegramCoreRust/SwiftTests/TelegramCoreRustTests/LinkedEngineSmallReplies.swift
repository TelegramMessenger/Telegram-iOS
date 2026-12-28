#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private final class SmallRepliesBignum: NSObject, MTBignum {
    var bytes: [UInt8] = []
}

private final class SmallRepliesBignumContext: NSObject, MTBignumContext {
    private func box(_ bignum: MTBignum) -> SmallRepliesBignum { bignum as! SmallRepliesBignum }
    private func strip(_ bytes: [UInt8]) -> [UInt8] { Array(bytes.drop(while: { $0 == 0 })) }
    func create() -> MTBignum { SmallRepliesBignum() }
    func clone(_ bignum: MTBignum) -> MTBignum {
        let copy = SmallRepliesBignum()
        copy.bytes = box(bignum).bytes
        return copy
    }
    func setConstantTime(_ other: MTBignum) {}
    func assignBin(to bignum: MTBignum, value: Data) { box(bignum).bytes = strip(Array(value)) }
    func assignHex(to bignum: MTBignum, value: String) { preconditionFailure() }
    func assignWord(to bignum: MTBignum, value: UInt) {
        var n = value
        var out: [UInt8] = []
        while n > 0 {
            out.append(UInt8(n & 0xff))
            n >>= 8
        }
        box(bignum).bytes = out.reversed()
    }
    func assignOne(to bignum: MTBignum) { box(bignum).bytes = [1] }
    func assignZero(to bignum: MTBignum) { box(bignum).bytes = [] }
    func isOne(_ bignum: MTBignum) -> Bool { box(bignum).bytes == [1] }
    func isZero(_ bignum: MTBignum) -> Bool { box(bignum).bytes.isEmpty }
    func getBin(_ bignum: MTBignum) -> Data { Data(box(bignum).bytes) }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { preconditionFailure() }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 {
        let lhs = strip(box(a).bytes)
        let rhs = strip(box(b).bytes)
        if lhs.count != rhs.count { return lhs.count < rhs.count ? -1 : 1 }
        for (x, y) in zip(lhs, rhs) where x != y { return x < y ? -1 : 1 }
        return 0
    }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        box(result).bytes = [1]
        return true
    }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure() }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure() }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure() }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure() }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt {
        var rem: UInt = 0
        for byte in box(a).bytes {
            rem = (rem * 256 + UInt(byte)) % mod
        }
        return rem
    }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { preconditionFailure() }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
}

private final class SmallRepliesCrypto: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext { SmallRepliesBignumContext() }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure() }
}

private final class SmallRepliesKeychain: NSObject, MTKeychain {
    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {}
    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! { nil }
    func number(forKey aKey: String!, group: String!) -> NSNumber! { nil }
    func removeObject(forKey aKey: String!, group: String!) {}
}

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func int(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    return PeerId(namespace: ._internalFromInt32Value(Int32(int(fields[0]))), id: ._internalFromInt64Value(int(fields[1])))
}

private func key(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func user(_ id: PeerId) -> TelegramUser {
    TelegramUser(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 1000), firstName: "U", lastName: nil, username: nil, phone: nil, photo: [],
        botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
        backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

private func channel(_ id: PeerId) -> TelegramChannel {
    TelegramChannel(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 2000), title: "C", username: nil, photo: [], creationDate: 1, version: 1,
        participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
        defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
        sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func events<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) throws -> Any {
    let expectation = XCTestExpectation(description: "terminal")
    let result = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { value in
        _ = result.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = result.modify { $0 + ["error \(error)"] }
        expectation.fulfill()
    }, completed: {
        _ = result.modify { $0 + ["done"] }
        expectation.fulfill()
    })
    defer { disposable.dispose() }
    guard XCTWaiter.wait(for: [expectation], timeout: 25) == .completed else {
        throw CocoaError(.featureUnsupported)
    }
    return result.with { $0 }
}

private func firstValue<T>(_ signal: Signal<T, NoError>) throws -> T {
    let expectation = XCTestExpectation(description: "value")
    let result = Atomic<T?>(value: nil)
    let disposable = (signal |> take(1)).start(next: { value in
        _ = result.swap(value)
    }, completed: {
        expectation.fulfill()
    })
    defer { disposable.dispose() }
    guard XCTWaiter.wait(for: [expectation], timeout: 25) == .completed, let value = result.with({ $0 }) else {
        throw CocoaError(.featureUnsupported)
    }
    return value
}

private func found(_ peers: [FoundPeer]) -> [Any] {
    peers.map { [key($0.peer.id), opt($0.subscribers)] as [Any] }
}

private func recommendedKey(_ collection: Int8, _ id: PeerId?) -> ItemCacheEntryId {
    let value = ValueBoxKey(length: 8)
    value.setInt64(0, value: id?.toInt64() ?? 0)
    return ItemCacheEntryId(collectionId: collection, key: value)
}

func observeLinkedEngineSmallReplies(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, scripted in
        let engine = TelegramEngine(account: account)
        for (method, values) in input["replies"] as! [String: [[String: Any]]] {
            scripted.enqueue(method, values.map { value in
                if let error = value["error"] as? String {
                    return .rpcError(400, error)
                }
                return .value(Data(value["bytes"] as! [UInt8]))
            })
        }
        func write(_ body: @escaping (Transaction) -> Void) throws {
            _ = try host.terminal(account.postbox.transaction(body))
        }
        func read(_ body: @escaping (Transaction) -> Any) throws -> Any {
            try host.first(account.postbox.transaction(body))
        }
        func store(_ peer: Peer) throws {
            try write { $0.updatePeersInternal([peer], update: { _, updated in updated }) }
        }
        func sent(_ method: String, _ count: Int) throws {
            let deadline = Date().addingTimeInterval(20)
            while scripted.payloads(method).count < count {
                if Date() > deadline {
                    throw CocoaError(.featureUnsupported)
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "user":
                try store(user(peerId(a[1])))
            case "group":
                try store(TelegramGroup(id: peerId(a[1]), title: "G", photo: [], participantCount: 3, role: .member, membership: .Member, flags: [],
                    defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 4))
            case "channel":
                try store(channel(peerId(a[1])))
            case "title":
                if a.count > 2 {
                    trace.append(try events(engine.peers.updatePeerTitle(peerId: peerId(a[1]), title: a[2] as! String)) { _ in "value" })
                }
            case "color":
                trace.append(try events(engine.peers.updatePeerNameColorAndEmoji(peerId: peerId(a[1]), nameColor: PeerNameColor(rawValue: Int32(int(a[2]))), backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil)) { _ in "value" })
            case "addContact":
                trace.append(try events(engine.contacts.addContactInteractively(peerId: peerId(a[1]), firstName: "F", lastName: "L", phoneNumber: "123", noteText: "", noteEntities: [], addToPrivacyExceptions: false)) { _ in "value" })
            case "contact":
                let id = peerId(a[1])
                trace.append(try read { transaction in
                    [opt((transaction.getPeer(id) as? TelegramUser)?.firstName), transaction.getContactPeerIds().contains(id)] as [Any]
                })
            case "photos":
                trace.append(try firstValue(engine.peers.requestPeerPhotos(peerId: peerId(a[1]))).map { photo in
                    [photo.image.imageId.id, photo.date, photo.index, photo.totalCount, opt(photo.messageId?.id)] as [Any]
                })
            case "adPeers":
                trace.append(try events(engine.peers.searchAdPeers(query: a[1] as! String)) { $0.count })
            case "search":
                let scopes: [String: TelegramSearchPeersScope] = ["everywhere": .everywhere, "channels": .channels, "groups": .groups, "privateChats": .privateChats, "bots": .bots, "posts": .globalPosts(allowPaidStars: nil)]
                let result = try firstValue(engine.contacts.searchRemotePeers(query: "qq", scope: scopes[a[1] as! String]!))
                trace.append([found(result.0), found(result.1)])
            case "assign":
                trace.append(try events(engine.peers.assignCollectibleUsername(username: a[1] as! String, to: nil, previousPeerId: nil)) { result -> Any in
                    if case .assigned = result {
                        return "assigned"
                    }
                    return "wallet"
                })
            case "callLink":
                trace.append(try events(engine.peers.joinCallLinkInformation(a[1] as! String)) { $0.members.map { key($0.id) } })
            case "callInvite":
                let id = MessageId(peerId: peerId(a[1]), namespace: Namespaces.Message.Cloud, id: Int32(int(a[2])))
                trace.append(try events(engine.peers.joinCallInvitationInformation(messageId: id)) { $0.members.map { key($0.id) } })
            case "recommended":
                let id = a[1] is NSNull ? nil : peerId(a[1])
                let value = try firstValue(engine.peers.recommendedChannels(peerId: id))
                trace.append(opt(value.map { [$0.channels.count, $0.count, $0.isHidden] as [Any] }))
            case "cacheRecommended":
                let id = peerId(a[1])
                let entry = CodableEntry(CachedRecommendedChannels(peerIds: (a[2] as! [Any]).map(peerId), count: 0, isHidden: false, timestamp: nil))!
                try write { $0.putItemCacheEntry(id: recommendedKey(Namespaces.CachedItemCollection.recommendedChannels, id), entry: entry) }
            case "refreshGlobal":
                trace.append(try events(engine.peers.requestGlobalRecommendedChannelsIfNeeded()) { _ in "value" })
            case "cacheApps":
                let entry = CodableEntry(CachedRecommendedChannels(peerIds: (a[1] as! [Any]).map(peerId), count: 1, isHidden: false, timestamp: nil))!
                try write { $0.putItemCacheEntry(id: recommendedKey(Namespaces.CachedItemCollection.recommendedApps, nil), entry: entry) }
            case "refreshApps":
                let disposable = engine.peers.requestRecommendedAppsIfNeeded().start()
                try sent("bots.getPopularAppBots", 1)
                disposable.dispose()
                trace.append("sent")
            case "secretChat":
                let provider = SmallRepliesCrypto()
                let cryptoNetwork = Network.makeForTesting(engine: scripted, basePath: account.basePath, encryptionProvider: provider)
                cryptoNetwork.context.keychain = SmallRepliesKeychain()
                let cryptoManager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/accounts-crypto", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
                var cryptoAccount: Account? = Account(accountManager: cryptoManager, id: account.id, basePath: account.basePath, testingEnvironment: true, postbox: account.postbox, network: cryptoNetwork, networkArguments: account.networkArguments, peerId: account.peerId, auxiliaryMethods: account.auxiliaryMethods, supplementary: true, isSupportUser: false)
                let cryptoEngine = TelegramEngine(account: cryptoAccount!)
                trace.append(try events(cryptoEngine.peers.createSecretChat(peerId: peerId(a[1]))) { _ in "value" })
                cryptoAccount = nil
                host.drainManager(cryptoManager)
            case "giftStatus":
                let gift = StarGift.UniqueGift(id: 1, giftId: 2, title: "T", number: 1, slug: "s", owner: nil,
                    attributes: [.originalInfo(senderPeerId: nil, recipientPeerId: peerId(a[1]), date: 1, text: nil, entities: nil)],
                    availability: .init(issued: 1, total: 1), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil,
                    valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil,
                    minOfferStars: nil, craftChancePermille: nil)
                trace.append(try events(engine.peers.updatePeerStarGiftStatus(peerId: peerId(a[1]), starGift: gift, expirationDate: nil)) { _ in "value" })
            default:
                preconditionFailure()
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = scripted.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
