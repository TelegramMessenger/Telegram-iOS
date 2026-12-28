#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias Fields = [String: Any]

private final class Number: NSObject, MTBignum {
    var limbs: [UInt32] = []
}

private func limbs(_ value: MTBignum) -> [UInt32] {
    (value as! Number).limbs
}

private func assign(_ value: MTBignum, _ limbs: [UInt32]) -> Bool {
    (value as! Number).limbs = limbs
    return true
}

private func trimmed(_ value: [UInt32]) -> [UInt32] {
    var result = value
    while result.last == 0 {
        result.removeLast()
    }
    return result
}

private func order(_ a: [UInt32], _ b: [UInt32]) -> Int32 {
    if a.count != b.count {
        return a.count < b.count ? -1 : 1
    }
    for index in stride(from: a.count - 1, through: 0, by: -1) where a[index] != b[index] {
        return a[index] < b[index] ? -1 : 1
    }
    return 0
}

private func sum(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result: [UInt32] = []
    var carry: UInt64 = 0
    for index in 0 ..< max(a.count, b.count) {
        let value = UInt64(index < a.count ? a[index] : 0) + UInt64(index < b.count ? b[index] : 0) + carry
        result.append(UInt32(truncatingIfNeeded: value))
        carry = value >> 32
    }
    result.append(UInt32(carry))
    return trimmed(result)
}

private func difference(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result = a
    var borrow: UInt32 = 0
    for index in 0 ..< result.count {
        let (first, firstBorrow) = result[index].subtractingReportingOverflow(index < b.count ? b[index] : 0)
        let (second, secondBorrow) = first.subtractingReportingOverflow(borrow)
        result[index] = second
        borrow = firstBorrow || secondBorrow ? 1 : 0
    }
    return trimmed(result)
}

private func product(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result = [UInt32](repeating: 0, count: a.count + b.count)
    result.withUnsafeMutableBufferPointer { result in
        a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                var i = 0
                while i < a.count {
                    var carry: UInt64 = 0
                    var j = 0
                    while j < b.count {
                        let value = UInt64(a[i]) &* UInt64(b[j]) &+ UInt64(result[i &+ j]) &+ carry
                        result[i &+ j] = UInt32(truncatingIfNeeded: value)
                        carry = value >> 32
                        j &+= 1
                    }
                    result[i &+ b.count] = UInt32(truncatingIfNeeded: carry)
                    i &+= 1
                }
            }
        }
    }
    return trimmed(result)
}

private func remainder(_ value: [UInt32], _ modulus: [UInt32]) -> [UInt32] {
    var result: [UInt32] = []
    for index in stride(from: value.count * 32 - 1, through: 0, by: -1) {
        var carry = (value[index / 32] >> UInt32(index % 32)) & 1
        var i = 0
        while i < result.count {
            let next = result[i] >> 31
            result[i] = (result[i] << 1) | carry
            carry = next
            i += 1
        }
        if carry != 0 {
            result.append(carry)
        }
        if order(result, modulus) >= 0 {
            result = difference(result, modulus)
        }
    }
    return result
}

private func montgomery(_ value: [UInt32], _ modulus: [UInt32], _ factor: UInt32) -> [UInt32] {
    let width = modulus.count
    var total = value + [UInt32](repeating: 0, count: 2 * width + 1 - value.count)
    total.withUnsafeMutableBufferPointer { total in
        modulus.withUnsafeBufferPointer { modulus in
            var i = 0
            while i < width {
                let multiplier = UInt64(total[i] &* factor)
                var carry: UInt64 = 0
                var j = 0
                while j < width {
                    let value = UInt64(total[i &+ j]) &+ multiplier &* UInt64(modulus[j]) &+ carry
                    total[i &+ j] = UInt32(truncatingIfNeeded: value)
                    carry = value >> 32
                    j &+= 1
                }
                var k = i &+ width
                while carry != 0 {
                    let value = UInt64(total[k]) &+ carry
                    total[k] = UInt32(truncatingIfNeeded: value)
                    carry = value >> 32
                    k &+= 1
                }
                i &+= 1
            }
        }
    }
    let result = trimmed(Array(total[width...]))
    return order(result, modulus) >= 0 ? difference(result, modulus) : result
}

private func power(_ base: [UInt32], _ exponent: [UInt32], _ modulus: [UInt32]) -> [UInt32] {
    var inverse: UInt32 = 1
    for _ in 0 ..< 5 {
        inverse = inverse &* (2 &- modulus[0] &* inverse)
    }
    let factor = 0 &- inverse
    var radix = [UInt32](repeating: 0, count: 2 * modulus.count)
    radix.append(1)
    var square = montgomery(product(remainder(base, modulus), remainder(radix, modulus)), modulus, factor)
    var result = montgomery(remainder(radix, modulus), modulus, factor)
    for index in 0 ..< exponent.count * 32 {
        if (exponent[index / 32] >> UInt32(index % 32)) & 1 != 0 {
            result = montgomery(product(result, square), modulus, factor)
        }
        square = montgomery(product(square, square), modulus, factor)
    }
    return montgomery(result, modulus, factor)
}

private final class Arithmetic: NSObject, MTBignumContext {
    func create() -> MTBignum { Number() }
    func clone(_ other: MTBignum) -> MTBignum { preconditionFailure() }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) {
        _ = assign(bignum, trimmed([UInt32(truncatingIfNeeded: value), UInt32(truncatingIfNeeded: value >> 32)]))
    }
    func assignHex(to bignum: MTBignum, value: String) { preconditionFailure() }
    func assignBin(to bignum: MTBignum, value: Data) {
        var result = [UInt32](repeating: 0, count: (value.count + 3) / 4)
        for (index, byte) in value.reversed().enumerated() {
            result[index / 4] |= UInt32(byte) << UInt32(8 * (index % 4))
        }
        _ = assign(bignum, trimmed(result))
    }
    func assignOne(to bignum: MTBignum) { self.assignWord(to: bignum, value: 1) }
    func assignZero(to bignum: MTBignum) { self.assignWord(to: bignum, value: 0) }
    func isOne(_ bignum: MTBignum) -> Bool { limbs(bignum) == [1] }
    func isZero(_ bignum: MTBignum) -> Bool { limbs(bignum).isEmpty }
    func getBin(_ bignum: MTBignum) -> Data {
        var result = Data()
        for limb in limbs(bignum).reversed() {
            for shift in [24, 16, 8, 0] {
                let byte = UInt8(truncatingIfNeeded: limb >> UInt32(shift))
                if byte != 0 || !result.isEmpty {
                    result.append(byte)
                }
            }
        }
        return result
    }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { preconditionFailure() }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 { order(limbs(a), limbs(b)) }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        assign(result, remainder(sum(limbs(a), limbs(b)), limbs(mod)))
    }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        let first = remainder(limbs(a), limbs(mod))
        let second = remainder(limbs(b), limbs(mod))
        return assign(result, order(first, second) >= 0 ? difference(first, second) : difference(sum(first, limbs(mod)), second))
    }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        assign(result, remainder(product(limbs(a), limbs(b)), limbs(mod)))
    }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        assign(result, power(limbs(a), limbs(b), limbs(mod)))
    }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        assign(result, sum(limbs(a), limbs(b)))
    }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        precondition(order(limbs(a), limbs(b)) >= 0)
        return assign(result, difference(limbs(a), limbs(b)))
    }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        assign(result, product(limbs(a), limbs(b)))
    }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        var square = limbs(a)
        var value: [UInt32] = [1]
        var remaining = limbs(b).first ?? 0
        while remaining != 0 {
            if remaining & 1 != 0 {
                value = product(value, square)
            }
            remaining >>= 1
            if remaining != 0 {
                square = product(square, square)
            }
        }
        return assign(result, value)
    }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt {
        var remainder: UInt64 = 0
        for limb in limbs(a).reversed() {
            remainder = (remainder << 32 | UInt64(limb)) % UInt64(mod)
        }
        return UInt(remainder)
    }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { preconditionFailure() }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
}

private final class Crypto: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext { Arithmetic() }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure() }
}

private final class MemoryKeychain: NSObject, MTKeychain {
    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {}
    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! { nil }
    func number(forKey aKey: String!, group: String!) -> NSNumber! { nil }
    func removeObject(forKey aKey: String!, group: String!) {}
}

private func outcome<T, E>(_ signal: Signal<T, E>, seconds: TimeInterval = 5, _ value: @escaping (T) -> Any) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = events.modify { $0 + [value(next)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error).replacingOccurrences(of: "TelegramCore.", with: "")] as [Any]] }
        ended.fulfill()
    }, completed: {
        _ = events.modify { $0 + ["done"] }
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: seconds) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func int(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func string(_ value: Any) -> String? {
    value as? String
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    return PeerId(namespace: ._internalFromInt32Value(Int32(int(fields[0]))), id: ._internalFromInt64Value(int(fields[1])))
}

private func key(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func time(_ value: Int32) -> Any {
    abs(Int64(value) - Int64(Date().timeIntervalSince1970)) < 120 ? "now" : value
}

private func makePeer(_ fields: Fields) throws -> Peer {
    let id = peerId(fields["id"]!)
    let name = fields["name"] as? String ?? ""
    let hash = fields["hash"].map { TelegramPeerAccessHash.personal(int($0)) }
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        let bot = fields["bot"] as? Bool ?? false
        return TelegramUser(id: id, accessHash: hash, firstName: name, lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: name, photo: [], participantCount: 3, role: .member, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 4)
    case Namespaces.Peer.CloudChannel:
        if fields["community"] as? Bool ?? false {
            return TelegramCommunity(id: id, accessHash: hash, title: name, photo: [], creationDate: 1, participationStatus: .member,
                flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
        }
        let broadcast = fields["broadcast"] as? Bool ?? false
        let forum = fields["forum"] as? Bool ?? false
        return TelegramChannel(id: id, accessHash: hash, title: name, username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
            flags: forum ? [.isForum] : [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func adminRights(_ rights: TelegramChatAdminRights?) -> Any {
    opt(rights.map { $0.rights.rawValue })
}

private func adminInfo(_ info: ChannelParticipantAdminInfo?) -> Any {
    opt(info.map { [adminRights($0.rights), key($0.promotedBy), $0.canBeEditedByAccountPeer] as [Any] })
}

private func describe(_ participant: ChannelParticipant?) -> Any {
    guard let participant else { return NSNull() }
    switch participant {
    case let .creator(id, info, rank):
        return ["creator", key(id), adminInfo(info), opt(rank)] as [Any]
    case let .member(id, invitedAt, info, banInfo, rank, subscriptionUntilDate):
        let ban: Any = opt(banInfo.map { [$0.rights.flags.rawValue, $0.rights.untilDate, key($0.restrictedBy), time($0.timestamp), $0.isMember] as [Any] })
        return ["member", key(id), time(invitedAt), adminInfo(info), ban, opt(rank), opt(subscriptionUntilDate)] as [Any]
    }
}

private func describe(_ value: RenderedChannelParticipant?) -> Any {
    guard let value else { return NSNull() }
    return [describe(value.participant), key(value.peer.id),
        value.peers.keys.map(key).sorted { $0.lexicographicallyPrecedes($1) },
        value.presences.keys.map(key).sorted { $0.lexicographicallyPrecedes($1) }] as [Any]
}

private func describe(_ participant: GroupParticipant) -> Any {
    switch participant {
    case let .creator(id, rank):
        return ["creator", key(id), opt(rank)] as [Any]
    case let .member(id, invitedBy, invitedAt, rank):
        return ["member", key(id), key(invitedBy), invitedAt, opt(rank)] as [Any]
    case let .admin(id, invitedBy, invitedAt, rank):
        return ["admin", key(id), key(invitedBy), invitedAt, opt(rank)] as [Any]
    }
}

private func botInfo(_ id: PeerId) -> CachedPeerBotInfo {
    CachedPeerBotInfo(peerId: id, botInfo: BotInfo(description: "", photo: nil, video: nil, commands: [], menuButton: .commands,
        privacyPolicyUrl: nil, appSettings: nil, verifierSettings: nil))
}

private func cachedData(_ kind: String, _ fields: Fields) -> CachedPeerData {
    func count(_ name: String) -> Int32? {
        fields[name].map { Int32(int($0)) }
    }
    let bots = (fields["bots"] as? [Any] ?? []).map { botInfo(peerId($0)) }
    switch kind {
    case "channel":
        return CachedChannelData().withUpdatedBotInfos(bots).withUpdatedParticipantsSummary(
            .init(memberCount: count("members"), adminCount: count("admins"), bannedCount: count("banned"), kickedCount: count("kicked")))
    case "community":
        return CachedCommunityData().withUpdatedKickedCount(count("kicked"))
    case "group":
        let roster = (fields["roster"] as? [[Any]])?.map { item -> GroupParticipant in
            let id = peerId(item[1])
            switch item[0] as! String {
            case "creator": return .creator(id: id, rank: nil)
            case "admin": return .admin(id: id, invitedBy: peerId(item[2]), invitedAt: Int32(int(item[3])), rank: string(item[4]))
            default: return .member(id: id, invitedBy: peerId(item[2]), invitedAt: Int32(int(item[3])), rank: string(item[4]))
            }
        }
        return CachedGroupData().withUpdatedBotInfos(bots).withUpdatedParticipants(roster.map { CachedGroupParticipants(participants: $0, version: 7) })
    default:
        return CachedUserData()
    }
}

private func describeCache(_ data: CachedPeerData?) -> Any {
    if let data = data as? CachedChannelData {
        let summary = data.participantsSummary
        return ["channel", opt(summary.memberCount), opt(summary.adminCount), opt(summary.bannedCount), opt(summary.kickedCount),
            data.botInfos.map { key($0.peerId) }, opt(data.guardBotId.map(key)), opt(data.boostsToUnrestrict)] as [Any]
    } else if let data = data as? CachedGroupData {
        let participants: Any = opt(data.participants.map { [$0.version, $0.participants.map(describe)] as [Any] })
        return ["group", participants, data.botInfos.map { key($0.peerId) }] as [Any]
    } else if let data = data as? CachedCommunityData {
        return ["community", opt(data.kickedCount)] as [Any]
    }
    return NSNull()
}

private func apply(_ a: [Any], account: Account, engine: TelegramEngine, host: OfflineAccountCase) throws -> Any {
    let peers = engine.peers
    func write(_ body: @escaping (Transaction) -> Void) throws -> Any {
        try host.terminal(account.postbox.transaction(body))
    }
    func read(_ body: @escaping (Transaction) -> Any) throws -> Any {
        try host.first(account.postbox.transaction(body))
    }
    switch a[0] as! String {
    case "seed":
        let records = try (a[1] as! [Fields]).map(makePeer)
        return try write { updatePeersCustom(transaction: $0, peers: records, update: { _, updated in updated }) }
    case "cache":
        let id = peerId(a[1])
        let data = cachedData(a[2] as! String, a[3] as! Fields)
        return try write { $0.updatePeerCachedData(peerIds: Set([id]), update: { _, _ in data }) }
    case "readCache":
        let id = peerId(a[1])
        return try read { describeCache($0.getPeerCachedData(peerId: id)) }
    case "presence":
        let id = peerId(a[1])
        return try write { $0.updatePeerPresencesInternal(presences: [id: TelegramUserPresence(status: .present(until: 9), lastActivity: 1)], merge: { _, updated in updated }) }
    case "checkTransfer":
        return outcome(peers.checkOwnershipTranfserAvailability(memberId: peerId(a[1]))) { _ in "value" }
    case "transfer":
        return outcome(peers.updateChatOwnership(peerId: peerId(a[1]), memberId: peerId(a[2]), password: a[3] as! String), seconds: 30) { list in
            list.map { [describe($0.0), describe($0.1)] as [Any] }
        }
    case "message":
        let id = peerId(a[1])
        let author = peerId(a[3])
        let rank = string(a[4])
        let forwarded = a[5] as! Bool
        return try write { transaction in
            let attributes: [MessageAttribute] = rank.map { [ParticipantRankMessageAttribute(rank: $0)] } ?? []
            let forward: StoreMessageForwardInfo? = forwarded ? StoreMessageForwardInfo(authorId: author, sourceId: nil, sourceMessageId: nil, date: 5, authorSignature: "s", psaType: nil, flags: []) : nil
            let _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: Int32(int(a[2]))),
                customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: Int32(int(a[2])), flags: [.Incoming],
                tags: [], globalTags: [], localTags: [], forwardInfo: forward, authorId: author, text: "t", attributes: attributes, media: [])], location: .Random)
            transaction.closeHistoryRange(peerId: id, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1)
        }
    case "readMessage":
        let id = MessageId(peerId: peerId(a[1]), namespace: Namespaces.Message.Cloud, id: Int32(int(a[2])))
        return try read { transaction in
            guard let message = transaction.getMessage(id) else { return NSNull() }
            let ranks = message.attributes.compactMap { ($0 as? ParticipantRankMessageAttribute)?.rank }
            return [ranks, opt(message.forwardInfo?.authorSignature), message.text] as [Any]
        }
    case "rank":
        let messageId = (a[3] as? NSNumber).map { MessageId(peerId: peerId(a[1]), namespace: Namespaces.Message.Cloud, id: $0.int32Value) }
        return outcome(peers.updateChatRank(peerId: peerId(a[1]), userId: peerId(a[2]), messageId: messageId, rank: string(a[4]))) { value in
            opt(value.map { [describe($0.0), describe($0.1)] as [Any] })
        }
    default: throw CocoaError(.featureUnsupported)
    }
}

private func withCryptoAccount(_ host: OfflineAccountCase, _ body: (Account, ScriptedEngine) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("linked-ownership-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
    let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    let engine = ScriptedEngine()
    let provider = Crypto()
    let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: provider)
    network.context.keychain = MemoryKeychain()
    let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: provider, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
    let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
    var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 1), basePath: directory.path, testingEnvironment: true, postbox: postbox, network: network, networkArguments: arguments, peerId: PeerId(1000), auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
    defer {
        account = nil
        host.drainManager(manager)
        _ = try? host.first(postbox.transaction { _ in true })
        _ = try? host.first(postbox.mediaBox.storageBox.all())
        _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
        postbox.mediaBox.dataQueue.sync {}
        Postbox.sharedQueue.sync {}
    }
    try body(try XCTUnwrap(account), engine)
}

func observeLinkedEngineChannelOwnership(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { _, _ in }
    try withCryptoAccount(host) { account, engine in
        let api = TelegramEngine(account: account)
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data((value as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        for a in input["actions"] as! [[Any]] {
            trace.append(try apply(a, account: account, engine: api, host: host))
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
