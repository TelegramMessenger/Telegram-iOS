#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z3aSecretKeyBytes() -> Data {
    Data((0 ..< 256).map { UInt8(truncatingIfNeeded: $0 * 7 + 3) })
}

private func z3aWithSecretPostbox(
    host: OfflineAccountCase,
    _ body: (Postbox, Network, ScriptedEngine, AccountAuxiliaryMethods) throws -> Void
) throws {
    _ = contractLogger
    initializeAccountManagement()
    let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    let directory = tempRoot.appendingPathComponent("z3a-secret-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(
        forceEncryptionIfNoSet: false,
        key: .init(data: Data(count: 32))!,
        salt: .init(data: Data(count: 16))!
    )
    let postbox = try host.first(openPostbox(
        basePath: directory.appendingPathComponent("postbox").path,
        seedConfiguration: telegramPostboxSeedConfiguration,
        encryptionParameters: encryption,
        timestampForAbsoluteTimeBasedOperations: 7200,
        isMainProcess: true,
        isTemporary: false,
        isReadOnly: false,
        useCopy: false,
        useCaches: false,
        removeDatabaseOnError: false
    ) |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    let engine = ScriptedEngine()
    let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: SessionContractEncryptionProvider())
    let auxiliary = AccountAuxiliaryMethods(
        fetchResource: { _, _, _, _ in nil },
        fetchResourceMediaReferenceHash: { _ in .single(nil) },
        prepareSecretThumbnailData: { _ in nil },
        backgroundUpload: { _, _, _ in .single(nil) }
    )
    defer {
        _ = try? host.first(postbox.transaction { _ in true })
        _ = try? host.first(postbox.mediaBox.storageBox.all())
        _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
        postbox.mediaBox.dataQueue.sync {}
        Postbox.sharedQueue.sync {}
    }
    try body(postbox, network, engine, auxiliary)
}

private func z3aSeedSecretChat(
    host: OfflineAccountCase,
    tx: Transaction,
    peerId: PeerId,
    layer: SecretChatSequenceBasedLayer
) -> SecretChatState {
    let peer = TelegramSecretChat(
        id: peerId,
        creationDate: 10,
        regularPeerId: PeerId(9001),
        accessHash: 123456,
        role: .creator,
        embeddedState: .active,
        messageAutoremoveTimeout: nil
    )
    updatePeersCustom(
        transaction: tx,
        peers: [host.fixtureUser(9001), host.fixtureUser(1000), peer],
        update: { _, updated in updated }
    )
    let key = SecretChatKey(
        fingerprint: 777,
        key: MemoryBuffer(data: z3aSecretKeyBytes()),
        validity: .sequenceBasedIndexRange(fromCanonicalIndex: 0),
        useCount: 0
    )
    let seq = SecretChatSequenceBasedLayerState(
        layerNegotiationState: SecretChatLayerNegotiationState(
            activeLayer: layer,
            locallyRequestedLayer: nil,
            remotelyRequestedLayer: nil
        ),
        rekeyState: nil,
        baseIncomingOperationIndex: 0,
        baseOutgoingOperationIndex: 0,
        topProcessedCanonicalIncomingOperationIndex: nil
    )
    let state = SecretChatState(
        role: .creator,
        embeddedState: .sequenceBasedLayer(seq),
        keychain: SecretChatKeychain(keys: [key]),
        keyFingerprint: nil,
        messageAutoremoveTimeout: nil
    )
    tx.setPeerChatState(peerId, state: state)
    return state
}

func observeLinkedZ3aSecretOps(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    let accountPeerId = PeerId(1000)
    switch kind {
    case "nonSecretOpEntry":
        var result: [String: Any] = [:]
        try z3aWithSecretPostbox(host: host) { postbox, network, engine, auxiliary in
            let peerId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(701))
            _ = try host.first(postbox.transaction { tx -> Bool in
                _ = z3aSeedSecretChat(host: host, tx: tx, peerId: peerId, layer: .layer73)
                tx.operationLogAddEntry(
                    peerId: peerId,
                    tag: OperationLogTags.SecretOutgoing,
                    tagLocalIndex: .automatic,
                    tagMergedIndex: .automatic,
                    contents: SynchronizePinnedChatsOperation(previousItemIds: [])
                )
                return true
            })
            let disposable = managedSecretChatOutgoingOperations(
                auxiliaryMethods: auxiliary,
                postbox: postbox,
                network: network,
                accountPeerId: accountPeerId,
                mode: .all
            ).start()
            defer { disposable.dispose() }
            _ = try host.first(postbox.transaction { _ in true })
            _ = try host.first(postbox.transaction { _ in true })
            result = ["sentCount": engine.payloads("messages.sendEncrypted").count]
        }
        return result
    case "sendNoEntitiesAcrossLayers":
        var result: [String: Any] = [:]
        try z3aWithSecretPostbox(host: host) { postbox, network, engine, auxiliary in
            let replyBytes = Data((input["sentReply"] as! [NSNumber]).map(\.uint8Value))
            engine.enqueue("messages.sendEncrypted", [.value(replyBytes), .value(replyBytes), .value(replyBytes)])
            let layers: [(Int64, SecretChatSequenceBasedLayer, SecretChatLayer)] = [
                (702, .layer73, .layer73),
                (703, .layer101, .layer101),
                (704, .layer144, .layer144)
            ]
            for (rawId, seqLayer, msgLayer) in layers {
                let peerId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(rawId))
                _ = try host.first(postbox.transaction { tx -> Bool in
                    let state = z3aSeedSecretChat(host: host, tx: tx, peerId: peerId, layer: seqLayer)
                    let uniqueId: Int64 = rawId * 100
                    let msg = StoreMessage(
                        peerId: peerId,
                        namespace: Namespaces.Message.Local,
                        customStableId: nil,
                        globallyUniqueId: uniqueId,
                        groupingKey: nil,
                        threadId: nil,
                        timestamp: 50,
                        flags: [.Unsent, .Sending],
                        tags: [],
                        globalTags: [],
                        localTags: [],
                        forwardInfo: nil,
                        authorId: accountPeerId,
                        text: "plain",
                        attributes: [],
                        media: []
                    )
                    let ids = tx.addMessages([msg], location: .Random)
                    let msgId = ids[uniqueId]!
                    let nextState = addSecretChatOutgoingOperation(
                        transaction: tx,
                        peerId: peerId,
                        operation: .sendMessage(layer: msgLayer, id: msgId, file: nil),
                        state: state
                    )
                    tx.setPeerChatState(peerId, state: nextState)
                    return true
                })
                _ = try host.terminal(managedSecretChatOutgoingOperations(
                    auxiliaryMethods: auxiliary,
                    postbox: postbox,
                    network: network,
                    accountPeerId: accountPeerId,
                    mode: .standaloneComplete(peerId: peerId)
                ))
            }
            result = ["sentCount": engine.payloads("messages.sendEncrypted").count]
        }
        return result
    case "missingEntryOnMarkCompleted":
        var result: [String: Any] = [:]
        try z3aWithSecretPostbox(host: host) { postbox, network, engine, auxiliary in
            let peerId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(706))
            let replyBytes = Data((input["sentReply"] as! [NSNumber]).map(\.uint8Value))
            let held = DispatchGroup()
            held.enter()
            var released = false
            defer { if !released { held.leave() } }
            engine.enqueue("messages.sendEncrypted", [.after(held, delay: .milliseconds(1), replyBytes)])
            let (tagIndex, msgId) = try host.first(postbox.transaction { tx -> (Int32, MessageId) in
                let state = z3aSeedSecretChat(host: host, tx: tx, peerId: peerId, layer: .layer73)
                let uniqueId: Int64 = 70600
                let msg = StoreMessage(
                    peerId: peerId,
                    namespace: Namespaces.Message.Local,
                    customStableId: nil,
                    globallyUniqueId: uniqueId,
                    groupingKey: nil,
                    threadId: nil,
                    timestamp: 50,
                    flags: [.Unsent, .Sending],
                    tags: [],
                    globalTags: [],
                    localTags: [],
                    forwardInfo: nil,
                    authorId: accountPeerId,
                    text: "vanish",
                    attributes: [],
                    media: []
                )
                let id = tx.addMessages([msg], location: .Random)[uniqueId]!
                let nextState = addSecretChatOutgoingOperation(
                    transaction: tx,
                    peerId: peerId,
                    operation: .sendMessage(layer: .layer73, id: id, file: nil),
                    state: state
                )
                tx.setPeerChatState(peerId, state: nextState)
                var found: Int32 = -1
                tx.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.SecretOutgoing, { entry in
                    found = entry.tagLocalIndex
                    return false
                })
                return (found, id)
            })
            let d = managedSecretChatOutgoingOperations(
                auxiliaryMethods: auxiliary,
                postbox: postbox,
                network: network,
                accountPeerId: accountPeerId,
                mode: .all
            ).start()
            defer { d.dispose() }
            let deadline = Date().addingTimeInterval(20.0)
            while Date() < deadline && engine.payloads("messages.sendEncrypted").count < 1 {
                Thread.sleep(forTimeInterval: 0.01)
            }
            _ = try host.first(postbox.transaction { tx -> Bool in
                tx.operationLogUpdateEntry(peerId: peerId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: tagIndex, { _ in
                    PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .update(SynchronizePinnedChatsOperation(previousItemIds: [])))
                })
                return true
            })
            released = true
            held.leave()
            let deadline2 = Date().addingTimeInterval(20.0)
            while Date() < deadline2 {
                let updated = try host.first(postbox.transaction { tx -> Bool in
                    if let m = tx.getMessage(msgId) {
                        return !m.flags.contains(.Unsent)
                    }
                    return true
                })
                if updated { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            result = ["sentCount": engine.payloads("messages.sendEncrypted").count]
        }
        return result
    case "declinedStandaloneMessage":
        var result: [String: Any] = [:]
        try z3aWithSecretPostbox(host: host) { postbox, network, engine, auxiliary in
            let peerId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(707))
            engine.enqueue("messages.sendEncrypted", [.error("ENCRYPTION_DECLINED")])
            _ = try host.first(postbox.transaction { tx -> Bool in
                let state = z3aSeedSecretChat(host: host, tx: tx, peerId: peerId, layer: .layer73)
                let contents = StandaloneSecretMessageContents(id: 70700, text: "declined", attributes: [], media: nil, file: nil)
                let nextState = addSecretChatOutgoingOperation(transaction: tx, peerId: peerId, operation: .sendStandaloneMessage(layer: .layer73, contents: contents), state: state)
                tx.setPeerChatState(peerId, state: nextState)
                return true
            })
            _ = try host.terminal(managedSecretChatOutgoingOperations(auxiliaryMethods: auxiliary, postbox: postbox, network: network, accountPeerId: accountPeerId, mode: .standaloneComplete(peerId: peerId)))
            let (operations, stored) = try host.first(postbox.transaction { tx -> (Int, Bool) in
                var operations = 0
                tx.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.SecretOutgoing, { _ in
                    operations += 1
                    return true
                })
                return (operations, tx.getTopPeerMessageId(peerId: peerId, namespace: Namespaces.Message.Local) != nil)
            })
            result = ["sentCount": engine.payloads("messages.sendEncrypted").count, "operations": operations, "stored": stored]
        }
        return result
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
