#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func lifeHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func lifeData(_ hex: String) -> Data {
    var result = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        result.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return result
}

private func lifeInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func lifeInt32(_ value: Any?) -> Int32 {
    (value as! NSNumber).int32Value
}

private func lifeOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private let lifeSecret = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(7))

private func lifePeerId(_ value: Any?) -> PeerId {
    let fields = value as! [Any]
    let id = PeerId.Id._internalFromInt64Value(lifeInt(fields[1]))
    switch fields[0] as! String {
    case "group": return PeerId(namespace: Namespaces.Peer.CloudGroup, id: id)
    case "channel": return PeerId(namespace: Namespaces.Peer.CloudChannel, id: id)
    case "secret": return PeerId(namespace: Namespaces.Peer.SecretChat, id: id)
    default: return PeerId(namespace: Namespaces.Peer.CloudUser, id: id)
    }
}

private func lifeState(_ fields: [String: Any]) -> SecretChatState {
    let keys = (fields["keys"] as! [[Any]]).map { key -> SecretChatKey in
        let validity: SecretChatKeyValidity = key[2] is NSNull ? .indefinite : .sequenceBasedIndexRange(fromCanonicalIndex: lifeInt32(key[2]))
        return SecretChatKey(fingerprint: lifeInt(key[0]), key: MemoryBuffer(data: lifeData(key[1] as! String)), validity: validity, useCount: lifeInt32(key[3]))
    }
    let embedded: SecretChatEmbeddedState
    switch fields["state"] as! String {
    case "terminated": embedded = .terminated
    case "accepting": embedded = .handshake(.accepting)
    case "requested": embedded = .handshake(.requested(g: 3, p: MemoryBuffer(data: lifeData(fields["p"] as! String)), a: MemoryBuffer(data: lifeData(fields["a"] as! String))))
    case "basic": embedded = .basicLayer
    default:
        let rekey = (fields["rekey"] as? [Any]).map { SecretChatRekeySessionState(id: lifeInt($0[1]), data: ($0[0] as! String) == "accepting" ? .accepting : .requesting) }
        embedded = .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: SecretChatLayerNegotiationState(activeLayer: SecretChatSequenceBasedLayer(rawValue: lifeInt32(fields["layer"]))!, locallyRequestedLayer: (fields["local"] as? NSNumber)?.int32Value, remotelyRequestedLayer: (fields["remote"] as? NSNumber)?.int32Value), rekeyState: rekey, baseIncomingOperationIndex: lifeInt32(fields["baseIn"]), baseOutgoingOperationIndex: lifeInt32(fields["baseOut"]), topProcessedCanonicalIncomingOperationIndex: nil))
    }
    return SecretChatState(role: (fields["role"] as! String) == "creator" ? .creator : .participant, embeddedState: embedded, keychain: SecretChatKeychain(keys: keys), keyFingerprint: nil, messageAutoremoveTimeout: (fields["timeout"] as? NSNumber)?.int32Value)
}

private func lifeDescription(_ state: SecretChatState) -> [String: Any] {
    var result: [String: Any] = ["role": state.role.rawValue, "timeout": lifeOptional(state.messageAutoremoveTimeout)]
    switch state.embeddedState {
    case .terminated:
        result["kind"] = "terminated"
    case .handshake(.accepting):
        result["kind"] = "accepting"
    case let .handshake(.requested(g, p, a)):
        result["kind"] = "requested"
        result["exchange"] = [g, lifeHex(p.makeData()), lifeHex(a.makeData())] as [Any]
    case .basicLayer:
        result["kind"] = "basic"
    case let .sequenceBasedLayer(sequence):
        result["kind"] = "sequence"
        result["layer"] = [sequence.layerNegotiationState.activeLayer.rawValue, lifeOptional(sequence.layerNegotiationState.locallyRequestedLayer), lifeOptional(sequence.layerNegotiationState.remotelyRequestedLayer)] as [Any]
        result["base"] = [sequence.baseIncomingOperationIndex, sequence.baseOutgoingOperationIndex, lifeOptional(sequence.topProcessedCanonicalIncomingOperationIndex)] as [Any]
        if let rekey = sequence.rekeyState {
            switch rekey.data {
            case .requesting: result["rekey"] = "requesting"
            case .requested: result["rekey"] = "requested"
            case .accepting: result["rekey"] = "accepting"
            case .accepted: result["rekey"] = "accepted"
            }
        } else {
            result["rekey"] = NSNull()
        }
    }
    result["keys"] = state.keychain.keys.map { key -> [Any] in
        let from: Any
        if case let .sequenceBasedIndexRange(value) = key.validity {
            from = value
        } else {
            from = NSNull()
        }
        return [key.fingerprint, lifeHex(key.key.makeData()), from, key.useCount]
    }
    result["digest"] = lifeOptional(state.keyFingerprint.map { [lifeHex($0.sha1.data()), lifeHex($0.sha256.data())] })
    return result
}

private func lifeOperation(_ contents: SecretChatOutgoingOperationContents, state: SecretChatState?) -> [Any] {
    switch contents {
    case let .initialHandshakeAccept(gA, accessHash, b):
        return ["accept", lifeHex(gA.makeData()), accessHash, b.makeData().count]
    case let .terminate(reportSpam, requestRemoteHistoryRemoval):
        return ["terminate", reportSpam, requestRemoteHistoryRemoval]
    case let .reportLayerSupport(layer, _, layerSupport):
        return ["report", layer.rawValue, layerSupport]
    case let .pfsRequestKey(layer, _, rekeySessionId, a):
        var matches = false
        if case let .sequenceBasedLayer(sequence) = state?.embeddedState {
            matches = sequence.rekeyState?.id == rekeySessionId
        }
        return ["requestKey", layer.rawValue, matches, a.makeData().count]
    case let .setMessageAutoremoveTimeout(layer, _, timeout, messageId):
        return ["timeout", layer.rawValue, timeout, messageId.id]
    case let .screenshotMessages(layer, _, globallyUniqueIds, messageId):
        return ["screenshot", layer.rawValue, globallyUniqueIds, messageId.id]
    case .noop:
        return ["noop"]
    default:
        return ["other"]
    }
}

private func lifeMessage(_ message: Message) -> [Any] {
    var flags: [String] = []
    if message.flags.contains(.Unsent) { flags.append("unsent") }
    if message.flags.contains(.Sending) { flags.append("sending") }
    if message.flags.contains(.Failed) { flags.append("failed") }
    var action = "text"
    for media in message.media {
        if let media = media as? TelegramMediaAction {
            switch media.action {
            case let .messageAutoremoveTimeoutUpdated(period, _): action = "timeout \(period)"
            case .historyScreenshot: action = "screenshot"
            default: action = "other"
            }
        }
    }
    return [message.id.namespace, flags, action, message.text, lifeOptional(message.author?.id.toInt64())]
}

private func lifeSnapshot(_ transaction: Transaction, _ peerId: PeerId) -> [String: Any] {
    var result: [String: Any] = [:]
    let state = transaction.getPeerChatState(peerId) as? SecretChatState
    result["state"] = lifeOptional(state.map(lifeDescription))
    result["peer"] = lifeOptional((transaction.getPeer(peerId) as? TelegramSecretChat).map { peer -> [Any] in
        [peer.embeddedState.rawValue, peer.role.rawValue, peer.accessHash, peer.creationDate, peer.regularPeerId.toInt64(), lifeOptional(peer.messageAutoremoveTimeout)]
    })
    var log: [[Any]] = []
    transaction.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.SecretOutgoing) { entry in
        let operation = entry.contents as! SecretChatOutgoingOperation
        log.append([entry.tagLocalIndex, entry.mergedIndex != nil, operation.delivered] + lifeOperation(operation.contents, state: state))
        return true
    }
    result["log"] = log
    var cloud: [[Any]] = []
    transaction.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.CloudChatRemoveMessages) { entry in
        if let operation = entry.contents as? CloudChatRemoveChatOperation {
            cloud.append([operation.peerId.toInt64(), operation.reportChatSpam, operation.deleteGloballyIfPossible, lifeOptional(operation.topMessageId?.id)])
        }
        return true
    }
    result["cloud"] = cloud
    switch transaction.getPeerChatListInclusion(peerId) {
    case .notIncluded:
        result["inclusion"] = NSNull()
    case let .ifHasMessagesOrOneOf(groupId, pinningIndex, minTimestamp):
        result["inclusion"] = [groupId.rawValue, lifeOptional(pinningIndex), lifeOptional(minTimestamp)] as [Any]
    }
    result["read"] = (transaction.getCombinedPeerReadState(peerId)?.states ?? []).map { namespace, readState -> [Any] in
        [namespace, readState.count, readState.markedUnread]
    }.sorted { lifeInt32($0[0]) < lifeInt32($1[0]) }
    var messages: [[Any]] = []
    transaction.withAllMessages(peerId: peerId) { message in
        messages.append(lifeMessage(message))
        return true
    }
    result["messages"] = messages
    result["interface"] = transaction.getPeerChatInterfaceState(peerId) != nil
    result["recent"] = transaction.getOrderedListItemIds(collectionId: Namespaces.OrderedItemList.RecentlySearchedPeerIds).contains(RecentPeerItemId(peerId).rawValue)
    if let filters = transaction.getPreferencesEntry(key: PreferencesKeys.chatListFilters)?.get(ChatListFiltersState.self)?.filters {
        result["filters"] = filters.map { filter -> Any in
            guard case let .filter(id, _, _, data) = filter else {
                return "all"
            }
            return [id, data.includePeers.peers.map { $0.toInt64() }, data.excludePeers.map { $0.toInt64() }] as [Any]
        }
    }
    return result
}

private func lifeRequest(method: String, payload: Data, keys: [[Any]]) -> [String: Any] {
    guard method == "messages.sendEncryptedService" else {
        return ["method": method, "payload": lifeHex(payload)]
    }
    let bytes = [UInt8](payload)
    var length = Int(bytes[28])
    var prefix = 1
    if length == 254 {
        length = Int(bytes[29]) | Int(bytes[30]) << 8 | Int(bytes[31]) << 16
        prefix = 4
    }
    let data = Data(bytes[(28 + prefix) ..< (28 + prefix + length)])
    var result: [String: Any] = ["method": method, "head": lifeHex(payload.prefix(28))]
    for fields in keys {
        let key = SecretChatKey(fingerprint: lifeInt(fields[0]), key: MemoryBuffer(data: lifeData(fields[1] as! String)), validity: .indefinite, useCount: 0)
        if let plain = withDecryptedMessageContents(parameters: SecretChatEncryptionParameters(key: key, mode: .v2(role: .participant)), data: MemoryBuffer(data: data)) {
            result["fingerprint"] = key.fingerprint
            result["plain"] = lifeHex(plain.makeData())
            break
        }
    }
    return result
}

private func lifeAction(_ action: [String: Any], transaction: Transaction, account: Account?, mediaBox: MediaBox, peerId: PeerId) {
    switch action["do"] as! String {
    case "update":
        let chat = Api.parse(Buffer(data: lifeData(action["chat"] as! String))) as! Api.EncryptedChat
        let request = (action["request"] as? [String: Any]).map { fields in
            SecretChatRequestData(g: lifeInt32(fields["g"]), p: MemoryBuffer(data: lifeData(fields["p"] as! String)), a: MemoryBuffer(data: lifeData(fields["a"] as! String)))
        }
        updateSecretChat(encryptionProvider: LinkedSecretOutCrypto(), accountPeerId: PeerId(1000), transaction: transaction, mediaBox: mediaBox, chat: chat, requestData: request)
    case "terminate":
        _internal_terminateSecretChat(transaction: transaction, peerId: peerId, requestRemoteHistoryRemoval: action["history"] as! Bool)
    case "add":
        let state = transaction.getPeerChatState(peerId) as! SecretChatState
        let updated = addSecretChatOutgoingOperation(transaction: transaction, peerId: peerId, operation: .noop(layer: .layer144, actionGloballyUniqueId: 1), state: state)
        transaction.setPeerChatState(peerId, state: updated)
    case "remove":
        _internal_removePeerChat(account: account!, transaction: transaction, mediaBox: mediaBox, peerId: peerId, reportChatSpam: action["spam"] as! Bool, deleteGloballyIfPossible: action["global"] as! Bool)
    default:
        preconditionFailure()
    }
}

private func lifeSeed(_ input: [String: Any], transaction: Transaction, host: OfflineAccountCase, peerId: PeerId) {
    var peers: [Peer] = [host.fixtureUser(1000)] + (input["users"] as! [NSNumber]).map { host.fixtureUser($0.int64Value) }
    if let accept = input["acceptOnThisDevice"] as? Bool {
        transaction.setPreferencesEntry(key: PreferencesKeys.secretChatSettings, value: PreferencesEntry(SecretChatSettings(acceptOnThisDevice: accept)))
    }
    if let chat = input["chat"] as? [String: Any] {
        let state = lifeState(chat)
        peers.append(TelegramSecretChat(id: lifeSecret, creationDate: 1, regularPeerId: PeerId(77), accessHash: 4007, role: state.role, embeddedState: state.embeddedState.peerState, messageAutoremoveTimeout: state.messageAutoremoveTimeout))
        transaction.setPeerChatState(lifeSecret, state: state)
    }
    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
    for _ in 0 ..< Int((input["queued"] as? NSNumber)?.int32Value ?? 0) {
        transaction.operationLogAddEntry(peerId: lifeSecret, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .none, contents: SecretChatOutgoingOperation(contents: .noop(layer: .layer144, actionGloballyUniqueId: 2), mutable: true, delivered: false))
    }
    if input["unread"] as? Bool ?? false {
        let state: PeerReadState = .indexBased(maxIncomingReadIndex: MessageIndex.lowerBound(peerId: peerId), maxOutgoingReadIndex: MessageIndex.lowerBound(peerId: peerId), count: 0, markedUnread: true)
        transaction.resetIncomingReadStates([peerId: [Namespaces.Message.SecretIncoming: state]])
    }
    if input["decorated"] as? Bool ?? false {
        let message = StoreMessage(peerId: peerId, namespace: peerId.namespace == Namespaces.Peer.SecretChat ? Namespaces.Message.Local : Namespaces.Message.Cloud, customStableId: nil, globallyUniqueId: 31, groupingKey: nil, threadId: nil, timestamp: 50, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(77), text: "old", attributes: [], media: [])
        let _ = transaction.addMessages([message], location: .UpperHistoryBlock)
        transaction.setPeerChatInterfaceState(peerId, state: StoredPeerChatInterfaceState(overrideChatTimestamp: 5, historyScrollMessageIndex: nil, associatedMessageIds: [], data: nil))
        transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 1))
        transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.RecentlySearchedPeerIds, item: OrderedItemListEntry(id: RecentPeerItemId(peerId).rawValue, contents: CodableEntry(data: Data())), removeTailIfCountExceeds: 20)
        _internal_updateChatListFiltersInteractively(transaction: transaction, { _ in
            let data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(peers: [peerId, PeerId(77)], pinnedPeers: []), excludePeers: [PeerId(78), peerId], color: nil)
            return [.allChats, .filter(id: 2, title: ChatFolderTitle(text: "f", entities: [], enableAnimations: true), emoticon: nil, data: data)]
        })
    }
}

private final class LifeSession {
    let postbox: Postbox
    let network: Network
    let engine: ScriptedEngine
    let account: Account?

    init(postbox: Postbox, network: Network, engine: ScriptedEngine, account: Account?) {
        self.postbox = postbox
        self.network = network
        self.engine = engine
        self.account = account
    }
}

private func lifeWithSession(host: OfflineAccountCase, withAccount: Bool, script: (ScriptedEngine) -> Void, _ body: (LifeSession) throws -> Void) throws {
    _ = contractLogger
    initializeAccountManagement()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("secret-life-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(count: 32))!, salt: .init(data: Data(count: 16))!)
    let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    let engine = ScriptedEngine()
    script(engine)
    let provider = LinkedSecretOutCrypto()
    let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: provider)
    network.context.keychain = LinkedSecretOutKeychain()
    var manager: AccountManager<TelegramAccountManagerTypes>?
    var session: LifeSession?
    defer {
        session = nil
        if let manager {
            host.drainManager(manager)
        }
        _ = try? host.first(postbox.transaction { _ in true })
        _ = try? host.first(postbox.mediaBox.storageBox.all())
        _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
        postbox.mediaBox.dataQueue.sync {}
        Postbox.sharedQueue.sync {}
    }
    var account: Account?
    if withAccount {
        let accounts = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        manager = accounts
        let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: provider, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        account = Account(accountManager: accounts, id: AccountRecordId(rawValue: 1), basePath: directory.path, testingEnvironment: true, postbox: postbox, network: network, networkArguments: arguments, peerId: PeerId(1000), auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
    }
    session = LifeSession(postbox: postbox, network: network, engine: engine, account: account)
    account = nil
    try body(session!)
}

func observeLinkedSecretOutLifecycle(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    if let bytes = input["serializePublic"] as? [UInt8] {
        var data = Data(bytes)
        if input["providerRoundTrip"] as? Bool == true {
            let context = LinkedSecretOutCrypto().createBignumContext()
            let number = context.create()
            context.assignBin(to: number, value: data)
            data = context.getBin(number)
        }
        let user = Api.InputUser.inputUser(.init(userId: 77, accessHash: 1077))
        return lifeHex(Api.functions.messages.requestEncryption(userId: user, randomId: 123, gA: TelegramApi.Buffer(data: data)).1.makeData())
    }
    var output: [String: Any] = [:]
    let actions = input["actions"] as! [[String: Any]]
    let withAccount = input["account"] as? Bool ?? false
    let sent = Atomic<[(String, Data)]>(value: [])
    let replies = Atomic<[String: [[String: Any]]]>(value: input["replies"] as? [String: [[String: Any]]] ?? [:])
    try lifeWithSession(host: host, withAccount: withAccount, script: { engine in
        for method in ["messages.getDhConfig", "messages.requestEncryption", "messages.sendEncryptedService", "messages.discardEncryption", "messages.reportEncryptedSpam", "messages.getFutureChatCreatorAfterLeave"] {
            engine.route(method) { payload in
                _ = sent.modify { $0 + [(method, payload)] }
                var reply: [String: Any]?
                _ = replies.modify { queue in
                    var queue = queue
                    if var items = queue[method], !items.isEmpty {
                        reply = items.removeFirst()
                        queue[method] = items
                    }
                    return queue
                }
                if let value = reply?["ok"] as? String {
                    return .value(lifeData(value))
                }
                return .error((reply?["error"] as? String) ?? "UNSCRIPTED")
            }
        }
    }, { session in
        let peerId = input["target"].map(lifePeerId) ?? lifeSecret
        _ = try host.first(session.postbox.transaction { transaction in
            lifeSeed(input, transaction: transaction, host: host, peerId: peerId)
        })
        var steps: [[String: Any]] = []
        for action in actions {
            var result: [String: Any] = [:]
            switch action["do"] as! String {
            case "create":
                let signal = _internal_createSecretChat(account: session.account!, peerId: PeerId(lifeInt(action["peer"])))
                |> map { peerId -> [String: Any] in
                    ["chat": [peerId.namespace._internalGetInt32Value(), peerId.id._internalGetInt64Value()]]
                }
                |> `catch` { error -> Signal<[String: Any], NoError> in
                    switch error {
                    case .generic: return .single(["error": "generic"])
                    case .limitExceeded: return .single(["error": "limit"])
                    case let .premiumRequired(peer): return .single(["error": "premium", "peer": peer.id.toInt64()])
                    }
                }
                result["result"] = try host.first(signal)
            case "check":
                _ = try host.first(_internal_checkPeerChatServiceActions(postbox: session.postbox, peerId: peerId))
            case "autoremove":
                _ = try host.first(_internal_setSecretChatMessageAutoremoveTimeoutInteractively(account: session.account!, peerId: peerId, timeout: (action["value"] as? NSNumber)?.int32Value))
            case "screenshot":
                _ = try host.first(_internal_addSecretChatMessageScreenshot(account: session.account!, peerId: peerId))
            case "successor":
                result["result"] = lifeOptional(try host.first(_internal_getFutureCreatorAfterLeave(account: session.account!, peerId: peerId))?.id.toInt64())
            case "removeAsync":
                _ = try host.first(_internal_removePeerChat(account: session.account!, peerId: peerId, reportChatSpam: action["spam"] as! Bool))
            default:
                let immediate = try host.first(session.postbox.transaction { transaction -> [String: Any] in
                    lifeAction(action, transaction: transaction, account: session.account, mediaBox: session.postbox.mediaBox, peerId: peerId)
                    return lifeSnapshot(transaction, peerId)
                })
                if action["immediate"] as? Bool ?? false {
                    result["immediate"] = immediate
                }
            }
            let expected = Int((action["await"] as? NSNumber)?.int32Value ?? 0)
            let deadline = Date().addingTimeInterval(10)
            var settled = false
            while !settled && Date() < deadline {
                let queued = try host.first(session.postbox.transaction { transaction -> Bool in
                    var merged = false
                    transaction.operationLogEnumerateEntries(peerId: lifeSecret, tag: OperationLogTags.SecretOutgoing) { entry in
                        merged = merged || entry.mergedIndex != nil
                        return true
                    }
                    var unsent = false
                    transaction.withAllMessages(peerId: peerId) { message in
                        unsent = unsent || message.flags.contains(.Unsent)
                        return true
                    }
                    return merged || unsent
                })
                settled = sent.with { $0.count } >= expected && (!withAccount || expected == 0 || !queued)
                if !settled {
                    Thread.sleep(forTimeInterval: 0.01)
                }
            }
            result["settled"] = settled
            result["snapshot"] = try host.first(session.postbox.transaction { transaction in
                lifeSnapshot(transaction, peerId)
            })
            steps.append(result)
        }
        output["steps"] = steps
    })
    let keys = (input["chat"] as? [String: Any])?["keys"] as? [[Any]] ?? []
    output["requests"] = sent.with { $0 }.map { lifeRequest(method: $0.0, payload: $0.1, keys: keys) }
    return output
}
#endif
