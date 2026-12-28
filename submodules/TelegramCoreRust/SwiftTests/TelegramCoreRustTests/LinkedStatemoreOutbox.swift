#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private let outboxMethods = [
    "messages.faveSticker", "messages.getFavedStickers", "messages.saveGif", "messages.getSavedGifs",
    "messages.saveRecentSticker", "messages.getRecentStickers", "messages.readMessageContents",
    "messages.getEmojiKeywords", "messages.getEmojiKeywordsDifference", "stories.incrementStoryViews", "stories.readStories",
    "stories.togglePeerStoriesHidden", "messages.readFeaturedStickers", "messages.getPinnedDialogs",
    "messages.reorderPinnedDialogs", "messages.readMentions", "messages.readReactions", "messages.readPollVotes",
    "stories.getPeerStories"
]

private func outboxPeer(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))
}

private func outboxMessage(_ peer: Int64, _ id: Int32) -> MessageId {
    MessageId(peerId: outboxPeer(peer), namespace: Namespaces.Message.Cloud, id: id)
}

private func outboxTag(_ kind: String) throws -> PeerOperationLogTag {
    switch kind {
    case "savedStickers": return OperationLogTags.SynchronizeSavedStickers
    case "savedGifs": return OperationLogTags.SynchronizeSavedGifs
    case "recent": return OperationLogTags.SynchronizeRecentlyUsedStickers
    case "consume": return OperationLogTags.SynchronizeConsumeMessageContents
    case "keywords": return OperationLogTags.SynchronizeEmojiKeywords
    case "viewStories": return OperationLogTags.SynchronizeViewStories
    case "peerStories": return OperationLogTags.SynchronizePeerStories
    case "featured": return OperationLogTags.SynchronizeMarkFeaturedStickerPacksAsSeen
    case "pinned": return OperationLogTags.SynchronizePinnedChats
    case "mentions": return OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages
    case "reactions": return OperationLogTags.SynchronizeMarkAllUnseenReactions
    case "polls": return OperationLogTags.SynchronizeMarkAllUnseenPollVotes
    default: throw CocoaError(.featureUnsupported)
    }
}

private func outboxAdd(_ kind: String, _ value: Int32, transaction: Transaction) throws {
    let wide = Int64(value)
    switch kind {
    case "savedStickers":
        addSynchronizeSavedStickersOperation(transaction: transaction, operation: .remove(id: wide, accessHash: 5))
    case "savedGifs":
        addSynchronizeSavedGifsOperation(transaction: transaction, operation: .remove(id: wide, accessHash: 5))
    case "recent":
        addSynchronizeRecentlyUsedMediaOperation(transaction: transaction, category: .stickers, operation: .remove(id: wide, accessHash: 5))
    case "consume":
        addSynchronizeConsumeMessageContentsOperation(transaction: transaction, messageIds: [outboxMessage(7, value)])
    case "keywords":
        addSynchronizeEmojiKeywordsOperation(transaction: transaction, inputLanguageCode: value == 1 ? "en" : "ru", languageCode: nil, fromVersion: nil)
    case "viewStories":
        _internal_addSynchronizeViewStoriesOperation(peerId: outboxPeer(7), storyId: value, transaction: transaction)
    case "peerStories":
        _internal_addSynchronizePeerStoriesOperation(peerId: outboxPeer(value == 1 ? 7 : 8), transaction: transaction)
    case "featured":
        addSynchronizeMarkFeaturedStickerPacksAsSeenOperation(transaction: transaction,
            ids: [ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: wide)])
    case "pinned":
        addSynchronizePinnedChatsOperation(transaction: transaction, groupId: .root)
    case "mentions":
        addSynchronizeMarkAllUnseenPersonalMessagesOperation(transaction: transaction, peerId: outboxPeer(value == 1 ? 7 : 8), maxId: value, threadId: nil, counterVersion: nil)
    case "reactions":
        addSynchronizeMarkAllUnseenReactionsOperation(transaction: transaction, peerId: outboxPeer(value == 1 ? 7 : 8), maxId: value, threadId: nil)
    case "polls":
        addSynchronizeMarkAllUnseenPollVotesOperation(transaction: transaction, peerId: outboxPeer(value == 1 ? 7 : 8), maxId: value, threadId: nil)
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func outboxStart(_ kind: String, account: Account) throws -> Disposable {
    let postbox = account.postbox
    let network = account.network
    let manager = account.stateManager!
    switch kind {
    case "savedStickers":
        return managedSynchronizeSavedStickersOperations(accountPeerId: account.peerId, postbox: postbox, network: network, revalidationContext: MediaReferenceRevalidationContext()).start()
    case "savedGifs":
        return managedSynchronizeSavedGifsOperations(accountPeerId: account.peerId, postbox: postbox, network: network, revalidationContext: MediaReferenceRevalidationContext()).start()
    case "recent":
        return managedSynchronizeRecentlyUsedMediaOperations(accountPeerId: account.peerId, postbox: postbox, network: network, category: .stickers, revalidationContext: MediaReferenceRevalidationContext()).start()
    case "consume":
        return managedSynchronizeConsumeMessageContentOperations(postbox: postbox, network: network, stateManager: manager).start()
    case "keywords":
        return managedSynchronizeEmojiKeywordsOperations(postbox: postbox, network: network).start()
    case "viewStories", "peerStories":
        return EmptyDisposable
    case "featured":
        return managedSynchronizeMarkFeaturedStickerPacksAsSeenOperations(postbox: postbox, network: network).start()
    case "pinned":
        return managedSynchronizePinnedChatsOperations(postbox: postbox, network: network, accountPeerId: account.peerId, stateManager: manager, tag: OperationLogTags.SynchronizePinnedChats).start()
    case "mentions":
        return managedSynchronizeMarkAllUnseenPersonalMessagesOperations(postbox: postbox, network: network, stateManager: manager).start()
    case "reactions":
        return managedSynchronizeMarkAllUnseenReactionsOperations(postbox: postbox, network: network, stateManager: manager).start()
    case "polls":
        return managedSynchronizeMarkAllUnseenPollVotesOperations(postbox: postbox, network: network, stateManager: manager).start()
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func outboxDescribe(_ entry: PeerMergedOperationLogEntry) -> String {
    switch entry.contents {
    case let operation as SynchronizeSavedStickersOperation:
        if case let .remove(id, _) = operation.content { return "remove:\(id)" }
        if case .sync = operation.content { return "sync" }
    case let operation as SynchronizeSavedGifsOperation:
        if case let .remove(id, _) = operation.content { return "remove:\(id)" }
        if case .sync = operation.content { return "sync" }
    case let operation as SynchronizeRecentlyUsedMediaOperation:
        if case let .remove(id, _) = operation.content { return "remove:\(id)" }
        if case .sync = operation.content { return "sync" }
    case let operation as SynchronizeConsumeMessageContentsOperation:
        return "messages:" + operation.messageIds.map { "\($0.id)" }.joined(separator: ",")
    case let operation as SynchronizeEmojiKeywordsOperation:
        return "language:\(operation.inputLanguageCode)"
    case let operation as SynchronizeViewStoriesOperation:
        return "story:\(operation.peerId.id._internalGetInt64Value()):\(operation.storyId)"
    case is SynchronizePeerStoriesOperation:
        return "peer:\(entry.peerId.id._internalGetInt64Value())"
    case let operation as SynchronizeMarkFeaturedStickerPacksAsSeenOperation:
        return "packs:" + operation.ids.map { $0.id }.sorted().map { "\($0)" }.joined(separator: ",")
    case let operation as SynchronizePinnedChatsOperation:
        return "pinned:\(operation.previousItemIds.count)"
    case let operation as SynchronizeMarkAllUnseenPersonalMessagesOperation:
        return "peer:\(entry.peerId.id._internalGetInt64Value()):\(operation.maxId)"
    case let operation as SynchronizeMarkAllUnseenReactionsOperation:
        return "peer:\(entry.peerId.id._internalGetInt64Value()):\(operation.maxId)"
    default:
        break
    }
    return "unexpected"
}

private func outboxSpin(_ seconds: Double, _ ready: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while !ready() {
        if Date() >= deadline {
            return false
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
    return true
}

func observeLinkedStatemoreOutbox(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    let tag = try outboxTag(kind)
    var output: [Any] = []
    try host.withAccount { account, engine in
        try host.first(account.postbox.transaction { transaction -> Void in
            let peers = [7, 8].map { id in
                TelegramUser(id: outboxPeer(Int64(id)), accessHash: .personal(77), firstName: "U", lastName: nil, username: nil,
                    phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                    storiesHidden: true, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                    subscriberCount: nil, verificationIconFileId: nil)
            }
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        })
        func entries() throws -> [PeerMergedOperationLogEntry] {
            try host.first(account.postbox.mergedOperationLogView(tag: tag, limit: 20)).entries
        }
        func requests() -> [[Any]] {
            outboxMethods.compactMap { method in
                let payloads = engine.payloads(method).map { $0.map { String(format: "%02x", $0) }.joined() }
                return payloads.isEmpty ? nil : [method, payloads]
            }
        }
        func total() -> Int {
            outboxMethods.reduce(0) { $0 + engine.payloads($1).count }
        }
        var running: Disposable?
        for step in input["steps"] as! [[Any]] {
            let name = step[0] as! String
            let value = (step.count > 1 ? (step[1] as? NSNumber)?.int32Value : nil) ?? 0
            switch name {
            case "add":
                try host.first(account.postbox.transaction { transaction -> Result<Void, Error> in
                    Result { try outboxAdd(kind, value, transaction: transaction) }
                }).get()
            case "start":
                running = try outboxStart(kind, account: account)
            case "await":
                let reached = outboxSpin(30) { total() >= Int(value) }
                output.append([reached, requests()] as [Any])
            case "drained":
                output.append(outboxSpin(30) { (try? entries().count) == Int(value) })
            case "removeFirst":
                guard let first = try entries().first else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try host.first(account.postbox.transaction { transaction -> Void in
                    let _ = transaction.operationLogRemoveEntry(peerId: first.peerId, tag: tag, tagLocalIndex: first.tagLocalIndex)
                })
            case "stop":
                running?.dispose()
                running = nil
            case "settle":
                let _ = outboxSpin(Double(value)) { false }
                output.append(requests())
            case "log":
                output.append(try entries().map(outboxDescribe))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        running?.dispose()
    }
    return output
}
#endif
