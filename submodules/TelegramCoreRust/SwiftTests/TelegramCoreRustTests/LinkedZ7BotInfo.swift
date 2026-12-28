#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func z7biData(_ value: Any?) throws -> Data {
    Data(try XCTUnwrap(value as? [UInt8]))
}

private func z7biChannel(_ id: Int64) -> TelegramChannel {
    TelegramChannel(
        id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)),
        accessHash: .personal(id + 1000),
        title: "Channel \(id)",
        username: nil,
        photo: [],
        creationDate: 100,
        version: 1,
        participationStatus: .member,
        info: .broadcast(TelegramChannelBroadcastInfo(flags: [])),
        flags: [],
        restrictionInfo: nil,
        adminRights: nil,
        bannedRights: nil,
        defaultBannedRights: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        emojiStatus: nil,
        approximateBoostLevel: nil,
        subscriptionUntilDate: nil,
        verificationIconFileId: nil,
        sendPaidMessageStars: nil,
        linkedMonoforumId: nil,
        linkedCommunityId: nil
    )
}

private func z7biBot(_ id: Int64, firstName: String) -> TelegramUser {
    TelegramUser(
        id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)),
        accessHash: .personal(id + 1000),
        firstName: firstName,
        lastName: nil,
        username: "bot\(id)",
        phone: nil,
        photo: [],
        botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil),
        restrictionInfo: nil,
        flags: [],
        emojiStatus: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        subscriberCount: nil,
        verificationIconFileId: nil
    )
}

private func z7biGiftFile(_ id: Int64) -> TelegramMediaFile {
    TelegramMediaFile(
        fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id),
        partialReference: nil,
        resource: EmptyMediaResource(),
        previewRepresentations: [],
        videoThumbnails: [],
        immediateThumbnailData: nil,
        mimeType: "application/x-tgsticker",
        size: 100,
        attributes: [],
        alternativeRepresentations: []
    )
}

private final class Z7DepEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "Z7DepEngine")
    private var replies: [String: [Data]] = [:]
    private var recorded: [(String, WrappedRequestMetadata, ((WrappedRequestMetadata) -> Bool)?)] = []

    func enqueue(_ method: String, _ data: Data) {
        lock.lock()
        replies[method, default: []].append(data)
        lock.unlock()
    }

    func dependencyMatrix() -> [[Bool]] {
        lock.lock()
        let items = recorded
        lock.unlock()
        return items.map { item in
            items.map { other in
                item.2?(other.1) ?? false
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
        if request.dependsOn != nil {
            recorded.append((method, request.metadata, request.dependsOn))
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

private func z7biWait(_ condition: @escaping () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 25)
    while !condition() && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
}

func observeLinkedZ7BotInfo(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = try XCTUnwrap(input["kind"] as? String)
    switch kind {
    case "bot_info":
        let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        let directory = tempRoot.appendingPathComponent("z7-bot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = contractLogger
        initializeAccountManagement()
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
        let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: false)
        |> mapToSignal { result -> Signal<Postbox, NoError> in
            if case let .postbox(p) = result { return .single(p) }
            return .complete()
        })
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let engine = ScriptedEngine()
        let encryptionProvider = SessionContractEncryptionProvider()
        let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: encryptionProvider)
        let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: encryptionProvider, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        var accountBox: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 1), basePath: directory.path, testingEnvironment: true, postbox: postbox, network: network, networkArguments: arguments, peerId: PeerId(1000), auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
        defer {
            accountBox = nil
            host.drainManager(manager)
            _ = try? host.first(postbox.transaction { _ in true })
            postbox.mediaBox.dataQueue.sync {}
            Postbox.sharedQueue.sync {}
        }
        let account = try XCTUnwrap(accountBox)
        let boolTrue = try z7biData(input["boolTrue"])
        engine.enqueue("bots.setBotInfo", [.value(boolTrue), .value(boolTrue), .value(boolTrue), .value(boolTrue)])
        let bot5 = z7biBot(5, firstName: "OldBot")
        let bot6 = z7biBot(6, firstName: "Bot6")
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            updatePeersCustom(transaction: transaction, peers: [bot5, bot6], update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: Set([bot5.id, bot6.id]), update: { peerId, _ in
                if peerId == bot5.id {
                    return CachedUserData()
                        .withUpdatedAbout("OldAbout")
                        .withUpdatedBotInfo(BotInfo(description: "OldDesc", photo: nil, video: nil, commands: [], menuButton: .commands, privacyPolicyUrl: nil, appSettings: nil, verifierSettings: nil))
                        .withUpdatedEditableBotInfo(EditableBotInfo(name: "OldBot", about: "OldAbout", description: "OldDesc"))
                } else {
                    return CachedUserData()
                        .withUpdatedEditableBotInfo(EditableBotInfo(name: "Bot6", about: "", description: "Old6"))
                }
            })
            return true
        })
        let nameOk = try host.terminal(_internal_updateBotName(account: account, peerId: bot5.id, name: "NewBot"))
        let aboutOk = try host.terminal(_internal_updateBotAbout(account: account, peerId: bot5.id, about: "NewAbout"))
        let desc5Ok = try host.terminal(_internal_updateBotDescription(account: account, peerId: bot5.id, description: "NewDesc"))
        let desc6Ok = try host.terminal(_internal_updateBotDescription(account: account, peerId: bot6.id, description: "New6"))
        let snap: [String: Any] = try host.first(account.postbox.transaction { transaction in
            let p5 = transaction.getPeer(bot5.id) as? TelegramUser
            let c5 = transaction.getPeerCachedData(peerId: bot5.id) as? CachedUserData
            let c6 = transaction.getPeerCachedData(peerId: bot6.id) as? CachedUserData
            return [
                "p5FirstName": p5?.firstName ?? "",
                "c5EditableName": c5?.editableBotInfo?.name ?? "",
                "c5About": c5?.about ?? "",
                "c5EditableAbout": c5?.editableBotInfo?.about ?? "",
                "c5BotDesc": c5?.botInfo?.description ?? "",
                "c5EditableDesc": c5?.editableBotInfo?.description ?? "",
                "c6BotInfoNil": c6?.botInfo == nil,
                "c6EditableDesc": c6?.editableBotInfo?.description ?? ""
            ]
        })
        return [
            "ok": [nameOk, aboutOk, desc5Ok, desc6Ok],
            "requests": engine.payloads("bots.setBotInfo").count,
            "snap": snap
        ] as [String: Any]
    case "peer_info_edges":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            let ch = z7biChannel(100)
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                updatePeersCustom(transaction: transaction, peers: [ch], update: { _, updated in updated })
                return true
            })
            let updatesTooLong = try z7biData(input["updatesTooLong"])
            engine.enqueue("channels.editTitle", [.error("CHAT_TITLE_INVALID")])
            engine.enqueue("channels.updateColor", [.value(updatesTooLong)])
            engine.enqueue("channels.updateEmojiStatus", [.value(updatesTooLong)])
            let titleErr = try host.first(
                _internal_updatePeerTitle(account: account, peerId: ch.id, title: "Bad")
                |> map { _ in "ok" }
                |> `catch` { err -> Signal<String, NoError> in .single(String(describing: err)) }
            )
            let colorOk = try host.terminal(_internal_updatePeerNameColor(account: account, peerId: ch.id, nameColor: PeerNameColor(rawValue: 2), backgroundEmojiId: nil))
            let gift = StarGift.UniqueGift(
                id: 77,
                giftId: 88,
                title: "Crown",
                number: 1,
                slug: "crown-1",
                owner: nil,
                attributes: [
                    .model(name: "M", file: z7biGiftFile(901), rarity: .rare, crafted: false),
                    .pattern(name: "P", file: z7biGiftFile(902), rarity: .uncommon),
                    .backdrop(name: "B", id: 1, innerColor: 1, outerColor: 2, patternColor: 3, textColor: 4, rarity: .rare),
                    .originalInfo(senderPeerId: nil, recipientPeerId: PeerId(5), date: 100, text: nil, entities: nil)
                ],
                availability: .init(issued: 1, total: 10),
                giftAddress: nil,
                resellAmounts: nil,
                resellForTonOnly: false,
                releasedBy: nil,
                valueAmount: nil,
                valueCurrency: nil,
                valueUsdAmount: nil,
                flags: [],
                themePeerId: nil,
                peerColor: nil,
                hostPeerId: nil,
                minOfferStars: nil,
                craftChancePermille: nil
            )
            let giftOk = try host.terminal(_internal_updatePeerStarGiftStatus(account: account, peerId: ch.id, starGift: gift, expirationDate: nil))
            out = ["titleErr": titleErr, "colorOk": colorOk, "giftOk": giftOk]
        }
        return out
    case "dependency_tags":
        let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        let directory = tempRoot.appendingPathComponent("z7-dep-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = contractLogger
        initializeAccountManagement()
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
        let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
        |> mapToSignal { result -> Signal<Postbox, NoError> in
            if case let .postbox(p) = result { return .single(p) }
            return .complete()
        })
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let depEngine = Z7DepEngine()
        let encryptionProvider = SessionContractEncryptionProvider()
        let network = Network.makeForTesting(engine: depEngine, basePath: directory.path, encryptionProvider: encryptionProvider)
        let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: encryptionProvider, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: depEngine)
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 1), basePath: directory.path, testingEnvironment: true, postbox: postbox, network: network, networkArguments: arguments, peerId: PeerId(1000), auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
        defer {
            account = nil
            host.drainManager(manager)
            _ = try? host.first(postbox.transaction { _ in true })
            postbox.mediaBox.dataQueue.sync {}
            Postbox.sharedQueue.sync {}
        }
        let acc = try XCTUnwrap(account)
        let ch1 = z7biChannel(100)
        let ch2 = z7biChannel(101)
        _ = try host.first(acc.postbox.transaction { transaction -> Bool in
            updatePeersCustom(transaction: transaction, peers: [ch1, ch2], update: { _, updated in updated })
            return true
        })
        let updatesTooLong = try z7biData(input["updatesTooLong"])
        let boolTrue = try z7biData(input["boolTrue"])
        depEngine.enqueue("channels.updateColor", updatesTooLong)
        depEngine.enqueue("channels.updateColor", updatesTooLong)
        depEngine.enqueue("channels.updateColor", updatesTooLong)
        depEngine.enqueue("channels.updateEmojiStatus", updatesTooLong)
        depEngine.enqueue("channels.updateEmojiStatus", updatesTooLong)
        depEngine.enqueue("account.updateBirthday", boolTrue)
        depEngine.enqueue("account.updateBirthday", boolTrue)
        _ = try host.terminal(_internal_updatePeerNameColor(account: acc, peerId: ch1.id, nameColor: PeerNameColor(rawValue: 1), backgroundEmojiId: nil))
        _ = try host.terminal(_internal_updatePeerProfileColor(account: acc, peerId: ch1.id, profileColor: PeerNameColor(rawValue: 2), profileBackgroundEmojiId: nil))
        _ = try host.terminal(_internal_updatePeerNameColor(account: acc, peerId: ch2.id, nameColor: PeerNameColor(rawValue: 1), backgroundEmojiId: nil))
        _ = try host.terminal(_internal_updatePeerEmojiStatus(account: acc, peerId: ch1.id, fileId: 10, expirationDate: nil))
        _ = try host.terminal(_internal_updatePeerEmojiStatus(account: acc, peerId: ch2.id, fileId: nil, expirationDate: nil))
        _ = try host.terminal(_internal_updateBirthday(account: acc, birthday: nil))
        _ = try host.terminal(_internal_updateBirthday(account: acc, birthday: TelegramBirthday(day: 1, month: 2, year: nil)))
        return depEngine.dependencyMatrix()
    case "birthdays_frozen":
        var count = 0
        try host.withAccount { account, engine in
            engine.enqueue("contacts.getBirthdays", [.error("FROZEN_METHOD_INVALID")])
            let sub = managedContactBirthdays(stateManager: account.stateManager).start()
            defer { sub.dispose() }
            z7biWait { engine.payloads("contacts.getBirthdays").count == 1 }
            for _ in 0 ..< 3 {
                engine.enqueue("help.getNearestDc", [.error("PROBE")])
                _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
            }
            count = engine.payloads("contacts.getBirthdays").count
        }
        return count
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
