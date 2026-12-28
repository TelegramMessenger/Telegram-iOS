#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private struct Z8NoticePayload: Codable, Equatable {
    let text: String
    let count: Int32
}

private final class Z8Bignum: NSObject, MTBignum, MTRsaPublicKey {
    var bytes = Data()
}

private final class Z8ZeroUBignumContext: NSObject, MTBignumContext {
    var zeroTriggerLength: Int = 32
    var multiplications = 0

    func create() -> MTBignum { Z8Bignum() }
    func clone(_ other: MTBignum) -> MTBignum {
        let copy = Z8Bignum()
        copy.bytes = (other as! Z8Bignum).bytes
        return copy
    }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) {
        (bignum as! Z8Bignum).bytes = Data([UInt8(truncatingIfNeeded: value)])
    }
    func assignHex(to bignum: MTBignum, value: String) {
        (bignum as! Z8Bignum).bytes = Data(value.utf8)
    }
    func assignBin(to bignum: MTBignum, value: Data) {
        (bignum as! Z8Bignum).bytes = value
    }
    func assignOne(to bignum: MTBignum) { (bignum as! Z8Bignum).bytes = Data([1]) }
    func assignZero(to bignum: MTBignum) { (bignum as! Z8Bignum).bytes = Data() }
    func isOne(_ bignum: MTBignum) -> Bool { (bignum as! Z8Bignum).bytes == Data([1]) }
    func isZero(_ bignum: MTBignum) -> Bool {
        let data = (bignum as! Z8Bignum).bytes
        return data.isEmpty || data.count == zeroTriggerLength
    }
    func getBin(_ bignum: MTBignum) -> Data { (bignum as! Z8Bignum).bytes }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { 1 }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 {
        let ab = (a as! Z8Bignum).bytes
        let bb = (b as! Z8Bignum).bytes
        if ab.count != bb.count { return ab.count < bb.count ? -1 : 1 }
        if ab == bb { return 0 }
        return ab.lexicographicallyPrecedes(bb) ? -1 : 1
    }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { true }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { true }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        multiplications += 1
        return true
    }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        (result as! Z8Bignum).bytes = Data([2])
        return true
    }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { true }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { true }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { true }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { true }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { true }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt { 7 }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool {
        (result as! Z8Bignum).bytes = Data([1])
        return true
    }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { Z8Bignum() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { Z8Bignum() }
}

private final class Z8Keychain: NSObject, MTKeychain {
    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {}
    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! { nil }
    func number(forKey aKey: String!, group: String!) -> NSNumber! { NSNumber(value: true) }
    func removeObject(forKey aKey: String!, group: String!) {}
}

private final class Z8ZeroUEncryptionProvider: NSObject, EncryptionProvider {
    var zeroTriggerLength: Int = 32
    private(set) var contexts: [Z8ZeroUBignumContext] = []

    var multiplications: Int {
        contexts.reduce(0) { $0 + $1.multiplications }
    }

    func createBignumContext() -> MTBignumContext {
        let context = Z8ZeroUBignumContext()
        context.zeroTriggerLength = zeroTriggerLength
        contexts.append(context)
        return context
    }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { Z8Bignum() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { Data() }
}

private func z8Wait(_ label: String, _ condition: () -> Bool) throws {
    let deadline = Date().addingTimeInterval(20)
    while !condition() {
        if Date() >= deadline {
            throw NSError(domain: "Z8AccountNotices", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

func observeLinkedZ8AccountNotices(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    switch kind {
    case "networkUsagePath":
        return accountNetworkUsageInfoPath(basePath: input["base"] as! String)
    case "passwordKdfZeroU":
        var isNil = false
        try host.withAccount { account, _ in
            let provider = Z8ZeroUEncryptionProvider()
            var pBytes = Data(repeating: 0xff, count: 256)
            pBytes[0] = 0xc7
            var bBytes = Data(repeating: 0x11, count: 256)
            bBytes[0] = 0x10
            let derivation = TwoStepPasswordDerivation.sha256_sha256_PBKDF2_HMAC_sha512_sha256_srp(
                salt1: Data([1, 2, 3, 4]),
                salt2: Data([5, 6, 7, 8]),
                iterations: 1000,
                g: 3,
                p: pBytes
            )
            let srp = TwoStepSRPSessionData(id: 42, B: bBytes)
            let result = passwordKDF(encryptionProvider: provider, keychain: Z8Keychain(), password: "secret", derivation: derivation, srpSessionData: srp)
            isNil = (result == nil)
        }
        return isNil
    case "kdfRounds":
        let rounds = Int32(input["rounds"] as! Int)
        var pBytes = Data(repeating: 0xff, count: 256)
        pBytes[0] = 0xc7
        var bBytes = Data(repeating: 0x11, count: 256)
        bBytes[0] = 0x10
        let derivation = TwoStepPasswordDerivation.sha256_sha256_PBKDF2_HMAC_sha512_sha256_srp(salt1: Data([1, 2, 3, 4]), salt2: Data([5, 6, 7, 8]), iterations: rounds, g: 3, p: pBytes)
        let updating = Z8ZeroUEncryptionProvider()
        updating.zeroTriggerLength = 0
        let updated = passwordUpdateKDF(encryptionProvider: updating, keychain: Z8Keychain(), password: "secret", derivation: derivation)
        let checking = Z8ZeroUEncryptionProvider()
        checking.zeroTriggerLength = 0
        _ = passwordKDF(encryptionProvider: checking, keychain: Z8Keychain(), password: "secret", derivation: derivation, srpSessionData: TwoStepSRPSessionData(id: 42, B: bBytes))
        let secure = TwoStepSecurePasswordDerivation.PBKDF2_HMAC_sha512(salt: Data([1, 2, 3, 4]), iterations: rounds)
        let secureUpdated = securePasswordUpdateKDF(password: "secret", derivation: secure)
        let secureHash = securePasswordKDF(password: "secret", derivation: secure)
        return [
            "updated": updated != nil,
            "multiplied": checking.multiplications > 0,
            "secureUpdatedLength": secureUpdated.map { $0.0.count as Any } ?? NSNull(),
            "secureHash": secureHash.map { Array($0) as Any } ?? NSNull()
        ]
    case "decryptWithoutSecret":
        var isNil = false
        try host.withAccount { account, _ in
            _ = try host.terminal(account.postbox.transaction { tx in
                tx.setKeychainEntry(Data(), forKey: "master-notification-secret")
            })
            let res = try host.first(decryptedNotificationPayload(account: account, data: Data(repeating: 1, count: 32)))
            isNil = (res == nil)
        }
        return isNil
    case "backupDataMissingKeys":
        var results: [Any] = []
        try host.withAccount { account, _ in
            let state = AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: nil, invalidatedChannels: [])
            let masterWithKey = MTDatacenterAuthInfo(authKey: Data(repeating: 0xaa, count: 16), authKeyId: 101, validUntilTimestamp: Int32.max, saltSet: [], authKeyAttributes: [:])!
            let extraWithoutKey = MTDatacenterAuthInfo(authKey: nil, authKeyId: 202, validUntilTimestamp: Int32.max, saltSet: [], authKeyAttributes: [:])!
            let extraWithKey = MTDatacenterAuthInfo(authKey: Data(repeating: 0xbb, count: 16), authKeyId: 303, validUntilTimestamp: Int32.max, saltSet: [], authKeyAttributes: [:])!
            let dict1 = NSMutableDictionary()
            dict1.setObject(masterWithKey, forKey: NSNumber(value: Int32(2)))
            dict1.setObject(extraWithoutKey, forKey: NSNumber(value: Int32(3)))
            dict1.setObject(extraWithKey, forKey: NSNumber(value: Int32(4)))
            let data1 = try NSKeyedArchiver.archivedData(withRootObject: dict1, requiringSecureCoding: false)
            _ = try host.terminal(account.postbox.transaction { tx in
                tx.setState(state)
                tx.setKeychainEntry(data1, forKey: "persistent:datacenterAuthInfoById")
            })
            let b1 = try host.first(accountBackupData(postbox: account.postbox))
            results.append(b1.map { ["master": $0.masterDatacenterId, "extraIds": Array($0.additionalDatacenterKeys.keys).sorted()] as [String: Any] } ?? NSNull())

            let masterWithoutKey = MTDatacenterAuthInfo(authKey: nil, authKeyId: 101, validUntilTimestamp: Int32.max, saltSet: [], authKeyAttributes: [:])!
            let dict2 = NSMutableDictionary()
            dict2.setObject(masterWithoutKey, forKey: NSNumber(value: Int32(2)))
            let data2 = try NSKeyedArchiver.archivedData(withRootObject: dict2, requiringSecureCoding: false)
            _ = try host.terminal(account.postbox.transaction { tx in
                tx.setKeychainEntry(data2, forKey: "persistent:datacenterAuthInfoById")
            })
            let b2 = try host.first(accountBackupData(postbox: account.postbox))
            results.append(b2 == nil)
        }
        return results
    case "accountCallbacks":
        var out: [String: Any] = [:]
        try host.withAccount { harness, engine in
            engine.enqueue("phone.declineConferenceCallInvite", [.value(Data(input["updatesReply"] as! [UInt8]))])
            engine.enqueue("updates.getDifference", [.value(Data(input["diffEmpty"] as! [UInt8]))])
            let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
            let subDir = tempRoot.appendingPathComponent("z8-acct-cb-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

            let enc = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(count: 32))!, salt: .init(data: Data(count: 16))!)
            let pbPath = subDir.appendingPathComponent("pb").path
            let pbOther = try host.first(openPostbox(basePath: pbPath, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: enc, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
            |> mapToSignal { res -> Signal<Postbox, NoError> in
                if case let .postbox(pb) = res { return .single(pb) }
                return .complete()
            })
            let postbox = try host.first(openPostbox(basePath: pbPath, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: enc, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
            |> mapToSignal { res -> Signal<Postbox, NoError> in
                if case let .postbox(pb) = res { return .single(pb) }
                return .complete()
            })
            pbOther.becomeMasterClient()
            _ = try host.first(pbOther.isMasterClient() |> filter { $0 })
            let manager = AccountManager<TelegramAccountManagerTypes>(basePath: subDir.appendingPathComponent("am").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { cur, _ in cur }, finishInitialization: {}))
            let net = Network.makeForTesting(engine: engine, basePath: subDir.path, encryptionProvider: SessionContractEncryptionProvider())
            let aux = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
            var acct: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 77), basePath: subDir.path, testingEnvironment: true, postbox: postbox, network: net, networkArguments: harness.networkArguments, peerId: PeerId(1000), auxiliaryMethods: aux, supplementary: false, isSupportUser: false)
            defer {
                acct?.shouldBeServiceTaskMaster.set(.single(.never))
                acct = nil
                host.drainManager(manager)
                _ = try? host.first(postbox.transaction { _ in true })
                _ = try? host.first(pbOther.transaction { _ in true })
                Postbox.sharedQueue.sync {}
            }
            let account = acct!
            let wasMaster = try host.first(postbox.isMasterClient())
            out["wasMaster"] = wasMaster

            let channelPeerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(555))
            let channel = TelegramChannel(id: channelPeerId, accessHash: .personal(77), title: "Promo", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
            _ = try host.terminal(postbox.transaction { tx in
                tx.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: PeerId(1000), state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 7200, seq: 0), invalidatedChannels: []))
                updatePeersCustom(transaction: tx, peers: [channel], update: { _, updated in updated })
                tx.replaceAdditionalChatListItems([PromoChatListItem(peerId: channelPeerId, kind: .proxy)])
            })

            account.shouldBeServiceTaskMaster.set(.single(.always))
            let becameMaster = try host.first(postbox.isMasterClient() |> filter { $0 })
            out["becameMaster"] = becameMaster

            let runningChanges = Atomic<[Bool]>(value: [])
            let runDisp = account.simBindReportRunning.get().start(next: { val in
                _ = runningChanges.modify { $0 + [val] }
            })
            defer { runDisp.dispose() }
            account.simBindStateContext?.reportRunning(1)
            try z8Wait("simBind true") { runningChanges.with { $0.contains(true) } }
            account.simBindStateContext?.reportRunning(-1)
            try z8Wait("simBind false") { runningChanges.with { $0.last == false && $0.contains(true) } }
            out["simBindToggled"] = true

            account.callSessionManager.dropOutgoingConferenceRequest(messageId: MessageId(peerId: PeerId(1000), namespace: Namespaces.Message.Cloud, id: 12))
            try z8Wait("decline called") { !engine.payloads("phone.declineConferenceCallInvite").isEmpty }
            out["declineSent"] = engine.payloads("phone.declineConferenceCallInvite").count

            account.viewTracker.resetPeerHoleManagement?(channelPeerId)
            out["resetHoleCalled"] = true
        }
        return out
    case "intermediateState":
        let state = AuthorizedAccountState.State(pts: 1, qts: 0, date: 100, seq: 0)
        let initial = AccountInitialState(state: state, peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        var parent = AccountMutableState(initialState: initial, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        var branch = parent.branch()
        let storyId = StoryId(peerId: PeerId(10), id: 5)
        branch.storedStories[storyId] = .deleted
        parent.merge(branch)
        let mergedStory = parent.storedStories[storyId] != nil

        let forumChannelId: Int64 = 401
        let emptyChatId: Int64 = 402
        let forumChannel = Api.Chat.channel(.init(flags: 1 << 30, flags2: 0, id: forumChannelId, accessHash: 9, title: "F", username: nil, photo: .chatPhotoEmpty, date: 1, restrictionReason: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, participantsCount: 77, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, emojiStatus: nil, level: nil, subscriptionUntilDate: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil, pinnedMsgId: nil))
        let emptyChat = Api.Chat.chatEmpty(.init(id: emptyChatId))
        parent.mergeChats([forumChannel, emptyChat])
        let forumPeerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(forumChannelId))
        let emptyPeerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(emptyChatId))
        parent.peers.removeValue(forKey: forumPeerId)
        parent.peers.removeValue(forKey: emptyPeerId)
        let isForum = parent.isPeerForum(peerId: forumPeerId)
        let isEmptyForum = parent.isPeerForum(peerId: emptyPeerId)
        let isUnknownForum = parent.isPeerForum(peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(499)))

        var appliedMemberCount: Int32 = -1
        for op in parent.operations {
            if case let .UpdateCachedPeerData(pid, fn) = op, pid == forumPeerId {
                if let cached = fn(nil) as? CachedChannelData {
                    appliedMemberCount = cached.participantsSummary.memberCount ?? -1
                }
            }
        }

        func makeEvents(_ delay: Int32?) -> AccountFinalStateEvents {
            AccountFinalStateEvents(addedIncomingMessageIds: [], addedReactionEvents: [], wasScheduledMessageIds: [], deletedMessageIds: [], updatedTypingActivities: [:], updatedWebpages: [:], updatedCalls: [], addedCallSignalingData: [], updatedGroupCallParticipants: [], groupCallMessageUpdates: [], storyUpdates: [], displayAlerts: [], dismissBotWebViews: [], joinChatWebViewDecisions: [], delayNotificatonsUntil: delay, updatedMaxMessageId: nil, updatedQts: nil, externallyUpdatedPeerId: Set(), authorizationListUpdated: false, updatedIncomingThreadReadStates: [:], updatedOutgoingThreadReadStates: [:], updateConfig: false, isPremiumUpdated: false, updatedStarsBalance: [:], updatedTonBalance: [:], walletTransferUpdates: [], walletTonConnectEvents: [], updatedWalletState: nil, updatedAgentSettings: nil, updatedStarsRevenueStatus: [:], sentScheduledMessageIds: Set(), reportMessageDelivery: Set(), addedConferenceInvitationMessagesIds: [], updatedStarGiftAuctionState: [:], updatedStarGiftAuctionMyState: [:], updatedEmojiGameInfo: nil)
        }
        let e0 = makeEvents(nil)
        let e1 = makeEvents(100)
        let e2 = makeEvents(250)
        let e3 = makeEvents(150)
        let u1 = e0.union(with: e1).delayNotificatonsUntil ?? -1
        let u2 = e1.union(with: e2).delayNotificatonsUntil ?? -1
        let u3 = e2.union(with: e3).delayNotificatonsUntil ?? -1

        return [
            "mergedStory": mergedStory,
            "isForum": isForum,
            "isEmptyForum": isEmptyForum,
            "isUnknownForum": isUnknownForum,
            "memberCount": appliedMemberCount,
            "delays": [u1, u2, u3],
        ]
    case "noticesAndView":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            engine.enqueue("help.getPromoData", [.value(Data(input["promoReply"] as! [UInt8]))])
            let te = TelegramEngine(account: account)
            let key = NoticeEntryKey(namespace: ValueBoxKey("z8ns"), key: ValueBoxKey("z8key"))
            let payload = Z8NoticePayload(text: "hello", count: 7)
            _ = try host.terminal(te.notices.set(id: key, item: payload))
            let stored1: Z8NoticePayload? = try host.first(account.postbox.transaction { tx in
                tx.getNoticeEntry(key: key)?.get(Z8NoticePayload.self)
            })
            _ = try host.terminal(te.notices.set(id: key, item: Optional<Z8NoticePayload>.none))
            let stored2: Z8NoticePayload? = try host.first(account.postbox.transaction { tx in
                tx.getNoticeEntry(key: key)?.get(Z8NoticePayload.self)
            })
            let suggestions = try host.first(te.notices.getServerProvidedSuggestions(reload: true))
            out["stored1"] = stored1.map { [$0.text, $0.count] as [Any] } ?? NSNull()
            out["stored2Nil"] = stored2 == nil
            out["suggestionsCount"] = suggestions.count
            out["promoCalls"] = engine.payloads("help.getPromoData").count

            let mgr = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/z8-notices-am", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { cur, _ in cur }, finishInitialization: {}))
            defer { host.drainManager(mgr) }
            let mgrKey = NoticeEntryKey(namespace: ValueBoxKey("z8m"), key: ValueBoxKey("k"))
            let seen = Atomic<[String?]>(value: [])
            let disp = mgr.noticeEntry(key: mgrKey).start(next: { view in
                let val = view.value?.get(Z8NoticePayload.self)?.text
                _ = seen.modify { $0 + [val] }
            })
            defer { disp.dispose() }
            try z8Wait("initial notice") { !seen.with { $0 }.isEmpty }
            _ = try host.terminal(mgr.transaction { tx in
                tx.setNotice(mgrKey, CodableEntry(Z8NoticePayload(text: "updated", count: 9))!)
            })
            try z8Wait("updated notice") { seen.with { $0.contains("updated") } }
            out["mgrSeen"] = seen.with { $0.map { $0 as Any? ?? NSNull() } }
        }
        return out
    case "postboxUpgrading":
        var out: [String: Any] = [:]
        try host.withAccount { harness, _ in
            let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
            let dir = tempRoot.appendingPathComponent("z8-upg-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            let mgr = AccountManager<TelegramAccountManagerTypes>(basePath: dir.appendingPathComponent("am").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { c, _ in c }, finishInitialization: {}))
            defer { host.drainManager(mgr) }
            let encOff = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 1, count: 32))!, salt: .init(data: Data(repeating: 2, count: 16))!)
            let encOn = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: true, key: .init(data: Data(repeating: 1, count: 32))!, salt: .init(data: Data(repeating: 2, count: 16))!)
            let aux = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })

            let id1 = AccountRecordId(rawValue: 501)
            let p1 = "\(dir.path)/\(accountRecordIdPathName(id1))/postbox"
            _ = try host.first(openPostbox(basePath: p1, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encOff, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
            |> mapToSignal { res -> Signal<Bool, NoError> in
                if case .postbox = res { return .single(true) }
                return .complete()
            })
            Postbox.sharedQueue.sync {}
            let acctFirst = try host.first(accountWithId(accountManager: mgr, networkArguments: harness.networkArguments, id: id1, encryptionParameters: encOff, supplementary: false, isSupportUser: false, rootPath: dir.path, beginWithTestingEnvironment: true, backupData: nil, auxiliaryMethods: aux, shouldKeepAutoConnection: false, encryptsDatabase: true))
            if case .upgrading = acctFirst {
                out["accountUpgrading"] = true
            } else {
                out["accountUpgrading"] = false
            }

            let id2 = AccountRecordId(rawValue: 502)
            let p2 = "\(dir.path)/\(accountRecordIdPathName(id2))/postbox"
            _ = try host.first(openPostbox(basePath: p2, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encOff, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
            |> mapToSignal { res -> Signal<Bool, NoError> in
                if case .postbox = res { return .single(true) }
                return .complete()
            })
            Postbox.sharedQueue.sync {}
            let vq = Queue()
            vq.sync {
                if let vb = SqliteValueBox(basePath: p2 + "/db", queue: vq, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: false, encryptionParameters: encOff, upgradeProgress: { _ in }) {
                    vb.begin()
                    let table = ValueBoxTable(id: 0, keyType: .int64, compactValuesOnCreation: false)
                    let key = ValueBoxKey(length: 8)
                    key.setInt64(0, value: 1)
                    var v: Int32 = 22
                    let buf = WriteBuffer()
                    buf.write(&v, offset: 0, length: 4)
                    vb.set(table, key: key, value: buf)
                    vb.commit()
                }
            }
            let standalone = try host.first(standaloneStateManager(accountManager: mgr, networkArguments: harness.networkArguments, id: id2, encryptionParameters: encOff, rootPath: dir.path, auxiliaryMethods: aux))
            out["standaloneNil"] = (standalone == nil)
        }
        return out
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
