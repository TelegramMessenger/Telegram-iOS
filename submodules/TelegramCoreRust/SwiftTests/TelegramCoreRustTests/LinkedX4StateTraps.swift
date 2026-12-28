#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private let x4Secret = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(77))
private let x4User = PeerId(4000)

private func x4Foreign() -> PostboxCoding {
    return SynchronizeConsumeMessageContentsOperation(messageIds: [])
}

private func x4Transaction(_ account: Account, _ host: OfflineAccountCase, _ body: @escaping (Transaction) -> Void) throws {
    _ = try host.first(account.postbox.transaction { transaction -> Bool in
        body(transaction)
        return true
    })
}

private func x4SecretState(_ top: Int32?) -> SecretChatState {
    return SecretChatState(role: .creator, embeddedState: .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: SecretChatLayerNegotiationState(activeLayer: .layer144, locallyRequestedLayer: nil, remotelyRequestedLayer: nil), rekeyState: nil, baseIncomingOperationIndex: 0, baseOutgoingOperationIndex: 0, topProcessedCanonicalIncomingOperationIndex: top)), keychain: SecretChatKeychain(keys: []), keyFingerprint: nil, messageAutoremoveTimeout: nil)
}

private func x4Decrypted(_ input: [String: Any], account: Account, host: OfflineAccountCase, contents: PostboxCoding, top: Int32?) throws {
    try host.seedUsers([4000], in: account)
    try x4Transaction(account, host) { transaction in
        let peer = TelegramSecretChat(id: x4Secret, creationDate: 1700, regularPeerId: x4User, accessHash: 99, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
        transaction.setPeerChatState(x4Secret, state: x4SecretState(top))
        transaction.operationLogAddEntry(peerId: x4Secret, tag: OperationLogTags.SecretIncomingDecrypted, tagLocalIndex: .manual(5), tagMergedIndex: .none, contents: contents)
    }
    try x4Transaction(account, host) { transaction in
        let _ = processSecretChatIncomingDecryptedOperations(encryptionProvider: account.network.encryptionProvider, mediaBox: account.postbox.mediaBox, transaction: transaction, peerId: x4Secret)
    }
}

private func x4Layer8(_ input: [String: Any]) -> PostboxCoding {
    let body = Data((input["body"] as! [NSNumber]).map { $0.uint8Value })
    return SecretChatIncomingDecryptedOperation(timestamp: 100, layer: 8, sequenceInfo: SecretChatOperationSequenceInfo(topReceivedOperationIndex: 0, operationIndex: 5), contents: MemoryBuffer(data: body), file: nil)
}

private func x4Reset(chatPeerIds: [PeerId], peerGroupIds: [PeerId: PeerGroupId], account: Account) {
    let chats = FetchedChatList(chatPeerIds: chatPeerIds, peers: AccumulatedPeers(), notificationSettings: [:], ttlPeriods: [:], viewForumAsMessages: [:], readStates: [:], mentionTagSummaries: [:], reactionTagSummaries: [:], pollVoteTagSummaries: [:], channelStates: [:], storeMessages: [], topMessageIds: [:], lowerNonPinnedIndex: nil, pinnedItemIds: nil, folderSummaries: [:], peerGroupIds: peerGroupIds, threadInfos: [:], inputStates: [])
    let _ = _internal_writeAccountResetForTesting(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, pts: 1, keepsHigherStoredPts: false, chats: chats, pinnedWriteMark: 0, followUps: DisposableSet()).start()
}

private func x4Outgoing(_ peerId: PeerId, _ id: Int32, group: Int64?, forward: PeerId, media: [Media]) -> StoreMessage {
    let attributes: [MessageAttribute] = [
        OutgoingMessageInfoAttribute(uniqueId: Int64(id) + 900, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil),
        ForwardSourceInfoAttribute(messageId: MessageId(peerId: forward, namespace: Namespaces.Message.Cloud, id: id))
    ]
    return StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: id), customStableId: nil, globallyUniqueId: Int64(id) + 900, groupingKey: group, threadId: nil, timestamp: 7000 + id, flags: [.Unsent], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(1000), text: "", attributes: attributes, media: media)
}

private func x4Send(_ messages: [StoreMessage], account: Account, host: OfflineAccountCase) throws {
    try x4Transaction(account, host) { transaction in
        let _ = transaction.addMessages(messages, location: .Random)
    }
    let ids = messages.compactMap { message -> MessageId? in
        if case let .Id(id) = message.id {
            return id
        }
        return nil
    }
    account.pendingMessageManager.updatePendingMessageIds(Set(ids))
    Thread.sleep(forTimeInterval: 30.0)
}

func observeLinkedX4StateTraps(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try host.withAccount { account, engine in
        switch input["case"] as! String {
        case "packs":
            try x4Transaction(account, host) { transaction in
                transaction.operationLogAddEntry(peerId: PeerId(0), tag: OperationLogTags.SynchronizeInstalledStickerPacks, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: x4Foreign())
                addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .stickers, content: .sync, noDelay: false)
            }
        case "featured":
            try x4Transaction(account, host) { transaction in
                transaction.operationLogAddEntry(peerId: PeerId(0), tag: OperationLogTags.SynchronizeMarkFeaturedStickerPacksAsSeen, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: x4Foreign())
                addSynchronizeMarkFeaturedStickerPacksAsSeenOperation(transaction: transaction, ids: [])
            }
        case "encrypted_foreign":
            try x4Transaction(account, host) { transaction in
                transaction.setPeerChatState(x4Secret, state: x4SecretState(nil))
                transaction.operationLogAddEntry(peerId: x4Secret, tag: OperationLogTags.SecretIncomingEncrypted, tagLocalIndex: .automatic, tagMergedIndex: .none, contents: x4Foreign())
                let _ = processSecretChatIncomingEncryptedOperations(transaction: transaction, peerId: x4Secret)
            }
        case "decrypted_foreign":
            try x4Decrypted(input, account: account, host: host, contents: x4Foreign(), top: nil)
        case "decrypted_missing":
            try x4Transaction(account, host) { transaction in
                let _ = processSecretChatIncomingDecryptedOperations(encryptionProvider: account.network.encryptionProvider, mediaBox: account.postbox.mediaBox, transaction: transaction, peerId: x4Secret)
            }
        case "hole_after_top":
            try x4Decrypted(input, account: account, host: host, contents: x4Layer8(input), top: 1)
        case "hole_from_start":
            try x4Decrypted(input, account: account, host: host, contents: x4Layer8(input), top: nil)
        case "unknown_space":
            try x4Transaction(account, host) { transaction in
                provedApplyIndexCalls(transaction: transaction, peerId: x4User, calls: [.addHole(sp: SyncCoreSpace(thread: 0, tag: 0, custom: 1), lo: 1, hi: 2)])
            }
        case "reset_chat":
            x4Reset(chatPeerIds: [x4User], peerGroupIds: [:], account: account)
            Thread.sleep(forTimeInterval: 30.0)
        case "reset_group":
            x4Reset(chatPeerIds: [], peerGroupIds: [x4User: Namespaces.PeerGroup.archive], account: account)
            Thread.sleep(forTimeInterval: 30.0)
        case "group_stats":
            engine.enqueue("messages.getPeerDialogs", [.value(Data((input["body"] as! [NSNumber]).map { $0.uint8Value }))])
            try x4Transaction(account, host) { transaction in
                transaction.addChatListHole(groupId: Namespaces.PeerGroup.archive, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: x4User, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 100)))
                transaction.setNeedsPeerGroupMessageStatsSynchronization(groupId: Namespaces.PeerGroup.archive, namespace: Namespaces.Message.Cloud)
            }
            let _ = synchronizeArchiveStatsOnce(postbox: account.postbox, network: account.network).start()
            Thread.sleep(forTimeInterval: 30.0)
        case "forward_content":
            try host.seedUsers([4000, 4001], in: account)
            try x4Send([x4Outgoing(x4User, 1, group: 5, forward: PeerId(4001), media: [TelegramMediaAction(action: .historyScreenshot)])], account: account, host: host)
        case "forward_sources":
            try host.seedUsers([4000, 4001, 4002], in: account)
            try x4Send([x4Outgoing(x4User, 1, group: nil, forward: PeerId(4001), media: []), x4Outgoing(x4User, 2, group: nil, forward: PeerId(4002), media: [])], account: account, host: host)
        case "forward_source_missing":
            try host.seedUsers([4000], in: account)
            try x4Send([x4Outgoing(x4User, 1, group: nil, forward: PeerId(4001), media: [])], account: account, host: host)
        case "forward_destination_missing":
            try host.seedUsers([4001], in: account)
            try x4Send([x4Outgoing(x4User, 1, group: nil, forward: PeerId(4001), media: [])], account: account, host: host)
        default:
            throw CocoaError(.coderInvalidValue)
        }
    }
    return NSNull()
}
#endif
