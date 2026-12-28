#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z8bWPData(_ hex: String) -> Data {
    var data = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        data.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return data
}

private func z8bWPParse<T>(_ value: Any?) throws -> T {
    let parsed = Api.parse(TelegramApi.Buffer(data: z8bWPData(value as! String)))
    guard let typed = parsed as? T else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return typed
}

private final class Z8bBignum: NSObject, MTBignum, MTRsaPublicKey {
    var bytes = Data()
}

private final class Z8bBignumContext: NSObject, MTBignumContext {
    func create() -> MTBignum { Z8bBignum() }
    func clone(_ other: MTBignum) -> MTBignum {
        let copy = Z8bBignum()
        copy.bytes = (other as! Z8bBignum).bytes
        return copy
    }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) {
        (bignum as! Z8bBignum).bytes = Data([UInt8(truncatingIfNeeded: value)])
    }
    func assignHex(to bignum: MTBignum, value: String) {
        (bignum as! Z8bBignum).bytes = Data(value.utf8)
    }
    func assignBin(to bignum: MTBignum, value: Data) {
        (bignum as! Z8bBignum).bytes = value
    }
    func assignOne(to bignum: MTBignum) { (bignum as! Z8bBignum).bytes = Data([1]) }
    func assignZero(to bignum: MTBignum) { (bignum as! Z8bBignum).bytes = Data() }
    func isOne(_ bignum: MTBignum) -> Bool { (bignum as! Z8bBignum).bytes == Data([1]) }
    func isZero(_ bignum: MTBignum) -> Bool { (bignum as! Z8bBignum).bytes.isEmpty }
    func getBin(_ bignum: MTBignum) -> Data { (bignum as! Z8bBignum).bytes }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { 1 }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 {
        let ab = (a as! Z8bBignum).bytes
        let bb = (b as! Z8bBignum).bytes
        if ab.count != bb.count { return ab.count < bb.count ? -1 : 1 }
        if ab == bb { return 0 }
        return ab.lexicographicallyPrecedes(bb) ? -1 : 1
    }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        (result as! Z8bBignum).bytes = Data([3])
        return true
    }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        (result as! Z8bBignum).bytes = Data([4])
        return true
    }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        (result as! Z8bBignum).bytes = Data([5])
        return true
    }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        (result as! Z8bBignum).bytes = Data([2])
        return true
    }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        (result as! Z8bBignum).bytes = Data([6])
        return true
    }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        (result as! Z8bBignum).bytes = Data([7])
        return true
    }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        (result as! Z8bBignum).bytes = Data([8])
        return true
    }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        (result as! Z8bBignum).bytes = Data([2])
        return true
    }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool {
        (result as! Z8bBignum).bytes = Data([1])
        return true
    }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt { 7 }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool {
        (result as! Z8bBignum).bytes = Data([1])
        return true
    }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { Z8bBignum() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { Z8bBignum() }
}

private final class Z8bSrpKeychain: NSObject, MTKeychain {
    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {}
    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! { nil }
    func number(forKey aKey: String!, group: String!) -> NSNumber! { NSNumber(value: true) }
    func removeObject(forKey aKey: String!, group: String!) {}
}

private final class Z8bSrpEncryptionProvider: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext { Z8bBignumContext() }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { Z8bBignum() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { Data() }
}

private func z8bWPTempDir(_ prefix: String) -> URL {
    let root = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    return root.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

func observeLinkedZ8bWalletPayments(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["case"] as! String
    var output: [String: Any] = [:]
    switch kind {
    case "wallet_srp_export":
        _ = contractLogger
        initializeAccountManagement()
        let dir = z8bWPTempDir("z8b-wallet-srp")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: ValueBoxEncryptionParameters.Key(data: Data(count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(count: 16))!)
        let postbox = try host.first(openPostbox(basePath: dir.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
        |> mapToSignal { result -> Signal<Postbox, NoError> in
            if case let .postbox(pb) = result { return .single(pb) }
            return .complete()
        })
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let engine = ScriptedEngine()
        engine.enqueue("wallet.exportSecretPhrase", [.rpcError(400, "PASSWORD_MISSING"), .value(z8bWPData(input["exportReply"] as! String))])
        engine.enqueue("account.getPassword", [.value(z8bWPData(input["passwordReply"] as! String))])
        let srpProvider = Z8bSrpEncryptionProvider()
        let network = Network.makeForTesting(engine: engine, basePath: dir.path, encryptionProvider: srpProvider)
        network.context.keychain = Z8bSrpKeychain()
        let args = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: srpProvider, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
        let aux = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 1), basePath: dir.path, testingEnvironment: true, postbox: postbox, network: network, networkArguments: args, peerId: PeerId(1000), auxiliaryMethods: aux, supplementary: true, isSupportUser: false)
        defer {
            account = nil
            host.drainManager(manager)
            _ = try? host.first(postbox.transaction { _ in true })
            _ = try? host.first(postbox.mediaBox.storageBox.all())
            _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
            postbox.mediaBox.dataQueue.sync {}
            Postbox.sharedQueue.sync {}
        }
        let wallet = TelegramEngine.Wallet(account: account!)
        let exported = try host.first(dematerialize(signal: wallet.requestSecretPhraseExport(password: "secret")))
        switch exported {
        case let .Next(val):
            output["token"] = val.token
            output["dcs"] = val.datacenterIds
        case let .Error(err):
            output["error"] = String(describing: err)
        case .Completion:
            output["error"] = "completed"
        }
        output["export"] = engine.payloads("wallet.exportSecretPhrase").map { Array($0) }
        output["password"] = engine.payloads("account.getPassword").map { Array($0) }

    case "upgrade_already_missing_ref":
        try host.withAccount { account, engine in
            let chanApi: Api.Chat = try z8bWPParse(input["channel"])
            let chanId = chanApi.peerId
            try host.first(account.postbox.transaction { transaction -> Void in
                updatePeers(transaction: transaction, accountPeerId: account.peerId, peers: AccumulatedPeers(transaction: transaction, chats: [chanApi], users: []))
            })
            engine.route("payments.upgradeStarGift") { _ in
                let _ = account.postbox.transaction { transaction in
                    let noHash = TelegramChannel(id: chanId, accessHash: nil, title: "C", username: nil, photo: [], creationDate: 100, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
                    transaction.updatePeersInternal([noHash], update: { _, updated in updated })
                }.start()
                return .rpcError(400, "STARGIFT_ALREADY_UPGRADED")
            }
            let event = try host.first(dematerialize(signal: _internal_upgradeStarGift(account: account, formId: nil, reference: .peer(peerId: chanId, id: 1), keepOriginalInfo: false)))
            if case let .Error(err) = event {
                output["error"] = String(describing: err)
            } else {
                output["error"] = "unexpected"
            }
            output["upgrade"] = engine.payloads("payments.upgradeStarGift").map { Array($0) }
            output["saved"] = engine.payloads("payments.getSavedStarGift").count
        }

    case "profile_gifts_reload_during_loading":
        try host.withAccount { account, engine in
            try host.seedUsers([1000], in: account)
            let replies = (input["pages"] as! [String]).map(z8bWPData)
            let stale = DispatchGroup()
            stale.enter()
            engine.enqueue("payments.getSavedStarGifts", [.value(replies[0]), .releasing(stale, replies[1]), .value(replies[2])])
            let context = ProfileGiftsContext(account: account, peerId: account.peerId)
            var states: [[Any]] = []
            var reloadOnLoading = false
            let subscription = context.state.start(next: { state in
                let row: [Any]
                switch state.dataState {
                case .loading:
                    row = ["loading", state.count.map { $0 as Any } ?? NSNull()]
                case let .ready(canLoadMore, nextOffset):
                    row = ["ready", state.count.map { $0 as Any } ?? NSNull(), canLoadMore, nextOffset.map { $0 as Any } ?? NSNull()]
                }
                states.append(row)
                if reloadOnLoading && state.dataState == .loading {
                    reloadOnLoading = false
                    context.reload()
                }
            })
            defer { subscription.dispose() }
            func waitUntil(_ predicate: () -> Bool) throws {
                let deadline = Date(timeIntervalSinceNow: 20)
                while !predicate() {
                    guard Date() < deadline else { throw CocoaError(.userCancelled) }
                    RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
                }
            }
            try waitUntil { states.last?.first as? String == "ready" }
            reloadOnLoading = true
            context.loadMore()
            try waitUntil { stale.wait(timeout: .now()) == .success }
            _ = try host.first(account.postbox.transaction { _ in true } |> deliverOnMainQueue)
            context.loadMore()
            _ = try host.first(account.postbox.transaction { _ in true } |> deliverOnMainQueue)
            output["stuck"] = states
            output["stuckRequests"] = engine.payloads("payments.getSavedStarGifts").count
            states = []
            context.reload()
            try waitUntil { states.last?.first as? String == "ready" && (states.last?[1] as? Int32) == 0 }
            output["recovered"] = states.last!
            output["requests"] = engine.payloads("payments.getSavedStarGifts").map { Array($0) }
        }

    default:
        throw CocoaError(.featureUnsupported)
    }
    return output
}
#endif
