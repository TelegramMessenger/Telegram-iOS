#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore

func synchNumber(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

func synchInt(_ value: Any) -> Int32 {
    (value as! NSNumber).int32Value
}

func synchBool(_ value: Any) -> Bool {
    (value as! NSNumber).boolValue
}

func synchHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

func synchPeerId(_ value: Any) -> PeerId {
    let spec = value as! [Any]
    let namespace: PeerId.Namespace
    switch spec[0] as! String {
    case "user", "bare": namespace = Namespaces.Peer.CloudUser
    case "group": namespace = Namespaces.Peer.CloudGroup
    case "channel", "monoforum": namespace = Namespaces.Peer.CloudChannel
    case "secret": namespace = Namespaces.Peer.SecretChat
    default: return PeerId(synchNumber(spec[1]))
    }
    return PeerId(namespace: namespace, id: ._internalFromInt64Value(synchNumber(spec[1])))
}

func synchPeerSpec(_ id: PeerId) -> [Any] {
    let kind: String
    switch id.namespace {
    case Namespaces.Peer.CloudUser: kind = "user"
    case Namespaces.Peer.CloudGroup: kind = "group"
    case Namespaces.Peer.CloudChannel: kind = "channel"
    case Namespaces.Peer.SecretChat: kind = "secret"
    default: kind = "other"
    }
    return [kind, id.id._internalGetInt64Value()]
}

final class LinkedSynchEnvironment {
    let host: OfflineAccountCase
    let postbox: Postbox
    let network: Network
    let engine: ScriptedEngine
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    let accountPeerId = PeerId(1000)
    let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
    var loops: [String: (Bool) throws -> Signal<Void, NoError>] = [:]
    var describe: (PostboxCoding) -> Any = { _ in "?" }
    var tags: [String: PeerOperationLogTag] = [:]
    var trace: [Any] = []
    private var running: [String: Disposable] = [:]
    private var managers: [Bool: AccountStateManager] = [:]

    private init(host: OfflineAccountCase, postbox: Postbox, network: Network, engine: ScriptedEngine, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        self.host = host
        self.postbox = postbox
        self.network = network
        self.engine = engine
        self.accountManager = accountManager
    }

    static func observe(_ input: [String: Any], host: OfflineAccountCase, configure: (LinkedSynchEnvironment) throws -> Void, perform: (String, [Any], LinkedSynchEnvironment) throws -> Void) throws -> Any {
        _ = contractLogger
        initializeAccountManagement()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("synch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(count: 32))!, salt: .init(data: Data(count: 16))!)
        let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
        |> mapToSignal { result -> Signal<Postbox, NoError> in
            if case let .postbox(postbox) = result {
                return .single(postbox)
            }
            return .complete()
        })
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let engine = ScriptedEngine()
        let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: SessionContractEncryptionProvider())
        let environment = LinkedSynchEnvironment(host: host, postbox: postbox, network: network, engine: engine, accountManager: accountManager)
        defer {
            environment.stopAll()
            environment.managers.removeAll()
            host.drainManager(accountManager)
            _ = try? host.first(postbox.transaction { _ in true })
            _ = try? host.first(postbox.mediaBox.storageBox.all())
            _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
            postbox.mediaBox.dataQueue.sync {}
            Postbox.sharedQueue.sync {}
        }
        for (method, replies) in (input["replies"] as? [String: [Any]]) ?? [:] {
            engine.enqueue(method, replies.map(synchReply))
        }
        let peerId = environment.accountPeerId
        try environment.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 1), invalidatedChannels: []))
        }
        try configure(environment)
        for action in input["actions"] as! [[Any]] {
            let name = action[0] as! String
            if try !environment.common(name, action) {
                try perform(name, action, environment)
            }
        }
        var requests: [String: Any] = [:]
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map(synchHex)
        }
        return ["trace": environment.trace, "requests": requests]
    }

    private static func synchReply(_ value: Any) -> ScriptedEngine.Reply {
        if let text = value as? String {
            return .error(text)
        }
        let list = value as! [Any]
        if list.count == 2, let text = list[1] as? String {
            return .rpcError(synchInt(list[0]), text)
        }
        return .value(Data(value as! [UInt8]))
    }

    func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
        try host.first(postbox.transaction(body))
    }

    func manager(core: Bool) throws -> AccountStateManager {
        if let manager = managers[core] {
            return manager
        }
        let manager = AccountStateManager(accountPeerId: accountPeerId, accountManager: accountManager, postbox: postbox, network: network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil, auxiliaryMethods: auxiliary, ignoresShortSentMessages: false, syncCoreVariant: core ? .core : .old)
        if core {
            manager.reset()
        }
        managers[core] = manager
        return manager
    }

    @discardableResult
    func wait(_ condition: () throws -> Bool) rethrows -> Bool {
        let deadline = Date().addingTimeInterval(25)
        while try !condition() {
            if Date() > deadline {
                return false
            }
            Thread.sleep(forTimeInterval: 0.005)
        }
        return true
    }

    func entries(_ tag: PeerOperationLogTag) throws -> [PeerMergedOperationLogEntry] {
        try host.first(postbox.mergedOperationLogView(tag: tag, limit: 100)).entries
    }

    func stopAll() {
        for disposable in running.values {
            disposable.dispose()
        }
        running.removeAll()
    }

    private func seedPeer(_ action: [Any]) throws {
        let spec = action[1] as! [Any]
        let id = synchPeerId(spec)
        let raw = synchNumber(spec[1])
        let peer: Peer
        switch spec[0] as! String {
        case "user":
            peer = TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        case "bare":
            peer = TelegramUser(id: id, accessHash: nil, firstName: "Bare", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        case "group":
            peer = TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
        case "channel", "monoforum":
            let monoforum = (spec[0] as! String) == "monoforum"
            peer = TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: monoforum ? [.isMonoforum] : [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        default:
            peer = TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(77), accessHash: 4007, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        }
        let group = action.count > 2 && !(action[2] is NSNull) ? synchInt(action[2]) : nil
        try transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
            if let group {
                transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: PeerGroupId(rawValue: group), pinningIndex: nil, minTimestamp: 5))
            }
        }
    }

    private func common(_ name: String, _ action: [Any]) throws -> Bool {
        switch name {
        case "peer":
            try seedPeer(action)
        case "start":
            let handle = action[1] as! String
            let core = synchBool(action[3])
            running[handle] = try loops[action[2] as! String]!(core).start()
        case "reset":
            try manager(core: false).reset()
        case "stop":
            running.removeValue(forKey: action[1] as! String)?.dispose()
        case "waitRequests":
            let method = action[1] as! String
            let count = Int(synchInt(action[2]))
            trace.append(["requests", method, wait { engine.payloads(method).count >= count }] as [Any])
        case "waitLog":
            let tag = tags[action[1] as! String]!
            let count = Int(synchInt(action[2]))
            trace.append(["log", try wait { try entries(tag).count == count }] as [Any])
        case "log":
            let tag = tags[action[1] as! String]!
            trace.append(try entries(tag).map { [synchPeerSpec($0.peerId), $0.tagLocalIndex, describe($0.contents)] as [Any] })
        case "remove":
            let tag = tags[action[1] as! String]!
            let index = Int(synchInt(action[2]))
            let entry = try entries(tag)[index]
            try transaction { transaction in
                _ = transaction.operationLogRemoveEntry(peerId: entry.peerId, tag: tag, tagLocalIndex: entry.tagLocalIndex)
            }
        case "foreign":
            let tag = tags[action[1] as! String]!
            let peerId = action.count > 2 ? synchPeerId(action[2]) : PeerId(0)
            try transaction { $0.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeEmojiKeywordsOperation(inputLanguageCode: "xx", languageCode: nil, fromVersion: nil)) }
        case "count":
            trace.append(engine.payloads(action[1] as! String).count)
        case "sleep":
            Thread.sleep(forTimeInterval: Double(synchInt(action[1])) / 1000.0)
        case "pts":
            let expected = synchInt(action[1])
            func pts() throws -> Int32 {
                try transaction { ($0.getState() as? AuthorizedAccountState)?.state?.pts ?? -1 }
            }
            wait { (try? pts()) == expected }
            trace.append(try pts())
        default:
            return false
        }
        return true
    }
}

func observeLinkedSynchOutbox(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    return try LinkedSynchEnvironment.observe(input, host: host, configure: { environment in
        environment.tags = [
            "consume": OperationLogTags.SynchronizeConsumeMessageContents,
            "grouped": OperationLogTags.SynchronizeGroupedPeers,
            "featured": OperationLogTags.SynchronizeMarkFeaturedStickerPacksAsSeen,
            "recent": OperationLogTags.SynchronizeRecentlyUsedStickers
        ]
        environment.describe = { contents in
            if let operation = contents as? SynchronizeConsumeMessageContentsOperation {
                return ["consume", operation.messageIds.map { [synchPeerSpec($0.peerId), $0.id] as [Any] }] as [Any]
            }
            if let operation = contents as? SynchronizeGroupedPeersOperation {
                return ["move", synchPeerSpec(operation.peerId), operation.groupId.rawValue] as [Any]
            }
            if let operation = contents as? SynchronizeMarkFeaturedStickerPacksAsSeenOperation {
                return ["seen", operation.ids.map { $0.id }] as [Any]
            }
            if let operation = contents as? SynchronizeRecentlyUsedMediaOperation {
                switch operation.content {
                case let .add(id, _, _): return ["add", id] as [Any]
                case let .remove(id, _): return ["remove", id] as [Any]
                case .clear: return ["clear"]
                case .sync: return ["sync"]
                }
            }
            return "other"
        }
        environment.loops["consume"] = { [unowned environment] core in
            managedSynchronizeConsumeMessageContentOperations(postbox: environment.postbox, network: environment.network, stateManager: try environment.manager(core: core))
        }
        environment.loops["grouped"] = { [unowned environment] core in
            managedSynchronizeGroupedPeersOperations(postbox: environment.postbox, network: environment.network, stateManager: try environment.manager(core: core))
        }
        environment.loops["featured"] = { [unowned environment] core in
            managedSynchronizeMarkFeaturedStickerPacksAsSeenOperations(postbox: environment.postbox, network: environment.network, stateManager: try environment.manager(core: core))
        }
        environment.loops["recent"] = { [unowned environment] core in
            managedSynchronizeRecentlyUsedMediaOperations(accountPeerId: environment.accountPeerId, postbox: environment.postbox, network: environment.network, category: .stickers, revalidationContext: MediaReferenceRevalidationContext(), stateManager: try environment.manager(core: core))
        }
    }, perform: { name, action, environment in
        switch name {
        case "consume":
            let ids = (action[1] as! [[Any]]).map { MessageId(peerId: synchPeerId($0[0]), namespace: Namespaces.Message.Cloud, id: synchInt($0[1])) }
            try environment.transaction { addSynchronizeConsumeMessageContentsOperation(transaction: $0, messageIds: ids) }
        case "consumeRaw":
            let peerId = synchPeerId(action[1])
            let ids = (action[2] as! [Any]).map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: synchInt($0)) }
            try environment.transaction { $0.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SynchronizeConsumeMessageContents, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeConsumeMessageContentsOperation(messageIds: ids)) }
        case "groupedRaw":
            let peerId = synchPeerId(action[1])
            let group = PeerGroupId(rawValue: synchInt(action[2]))
            try environment.transaction { $0.operationLogAddEntry(peerId: PeerId(0), tag: OperationLogTags.SynchronizeGroupedPeers, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeGroupedPeersOperation(peerId: peerId, groupId: group)) }
        case "move":
            let peerId = synchPeerId(action[1])
            let group = PeerGroupId(rawValue: synchInt(action[2]))
            try environment.transaction { _internal_updatePeerGroupIdInteractively(transaction: $0, peerId: peerId, groupId: group) }
        case "seen":
            let ids = (action[1] as! [Any]).map { ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: synchNumber($0)) }
            try environment.transaction { addSynchronizeMarkFeaturedStickerPacksAsSeenOperation(transaction: $0, ids: ids) }
        case "recentForeign":
            try environment.transaction { $0.operationLogAddEntry(peerId: PeerId(0), tag: OperationLogTags.SynchronizeRecentlyUsedStickers, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeGroupedPeersOperation(peerId: PeerId(5), groupId: .root)) }
        case "recentAdd":
            let id = synchNumber(action[1])
            let reference = action[2] is NSNull ? nil : Data(action[2] as! [UInt8])
            let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 1000, size: nil, fileReference: reference, fileName: nil)
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [], alternativeRepresentations: [])
            try environment.transaction { addSynchronizeRecentlyUsedMediaOperation(transaction: $0, category: .stickers, operation: .add(id: id, accessHash: id + 1000, fileReference: .standalone(media: file))) }
        case "recentClear":
            try environment.transaction { addSynchronizeRecentlyUsedMediaOperation(transaction: $0, category: .stickers, operation: .clear) }
        case "inclusion":
            let peerId = synchPeerId(action[1])
            environment.trace.append(try environment.transaction { transaction -> Any in
                switch transaction.getPeerChatListInclusion(peerId) {
                case .notIncluded: return "notIncluded"
                case let .ifHasMessagesOrOneOf(groupId, pinningIndex, minTimestamp): return [groupId.rawValue, pinningIndex.map { $0 as Any } ?? NSNull(), minTimestamp.map { $0 as Any } ?? NSNull()] as [Any]
                }
            })
        default:
            throw CocoaError(.featureUnsupported)
        }
    })
}
#endif
