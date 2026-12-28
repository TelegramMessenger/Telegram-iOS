#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func outboxTag(_ kind: String) -> PeerOperationLogTag {
    switch kind {
    case "pinned":
        return OperationLogTags.SynchronizePinnedChats
    case "pinnedSaved":
        return OperationLogTags.SynchronizePinnedSavedChats
    case "grouped":
        return OperationLogTags.SynchronizeGroupedPeers
    case "stickers":
        return OperationLogTags.SynchronizeInstalledStickerPacks
    case "masks":
        return OperationLogTags.SynchronizeInstalledMasks
    case "emoji":
        return OperationLogTags.SynchronizeInstalledEmoji
    case "featured":
        return OperationLogTags.SynchronizeMarkFeaturedStickerPacksAsSeen
    case "savedStickers":
        return OperationLogTags.SynchronizeSavedStickers
    case "savedGifs":
        return OperationLogTags.SynchronizeSavedGifs
    case "recent":
        return OperationLogTags.SynchronizeRecentlyUsedStickers
    case "consume":
        return OperationLogTags.SynchronizeConsumeMessageContents
    case "drafts":
        return OperationLogTags.SynchronizeChatInputStates
    case "remove":
        return OperationLogTags.CloudChatRemoveMessages
    case "viewed":
        return OperationLogTags.SynchronizeViewStories
    case "filters":
        return OperationLogTags.SynchronizeChatListFilters
    case "appLog":
        return OperationLogTags.SynchronizeAppLogEvents
    case "peerStories":
        return OperationLogTags.SynchronizePeerStories
    case "localization":
        return OperationLogTags.SynchronizeLocalizationUpdates
    default:
        return OperationLogTags.SynchronizeEmojiKeywords
    }
}

private var appLogContext: AppLogEventContext?

private func queueOperation(_ driver: CoreExecDriver, _ kind: String, _ arguments: [Any]) throws {
    let accountPeerId = driver.account.peerId
    let postbox = driver.account.postbox
    if kind == "appLogSync" {
        invokeAppLogEventsSynchronization(postbox: postbox)
        return
    }
    if kind == "appLogContext" {
        appLogContext = makeAppLogEventContext(postbox: postbox)
        return
    }
    if kind == "appLog" {
        _internal_addAppLogEvent(postbox: postbox, time: arguments[0] as! Double, type: arguments[1] as! String, data: .dictionary(["k": .string("v")]), context: appLogContext)
        return
    }
    try driver.transaction { transaction in
        switch kind {
        case "pinned":
            addSynchronizePinnedChatsOperation(transaction: transaction, groupId: .root)
        case "pinnedSaved":
            addSynchronizePinnedSavedChatsOperation(transaction: transaction, accountPeerId: accountPeerId)
        case "grouped":
            _internal_updatePeerGroupIdInteractively(transaction: transaction, peerId: coreExecPeerId(arguments[0]), groupId: PeerGroupId(rawValue: Int32(arguments[1] as! Int)))
        case "stickers":
            addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .stickers, content: .sync, noDelay: true)
        case "masks":
            addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .masks, content: .sync, noDelay: true)
        case "emoji":
            addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: .emoji, content: .sync, noDelay: true)
        case "featured":
            addSynchronizeMarkFeaturedStickerPacksAsSeenOperation(transaction: transaction, ids: (arguments[0] as! [Int]).map { ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: Int64($0)) })
        case "savedStickers":
            addSynchronizeSavedStickersOperation(transaction: transaction, operation: .sync)
        case "savedGifs":
            addSynchronizeSavedGifsOperation(transaction: transaction, operation: .sync)
        case "recent":
            addSynchronizeRecentlyUsedMediaOperation(transaction: transaction, category: .stickers, operation: .sync)
        case "consume":
            let peerId = coreExecPeerId(arguments[0])
            addSynchronizeConsumeMessageContentsOperation(transaction: transaction, messageIds: (arguments[1] as! [Int]).map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32($0)) })
        case "drafts":
            addSynchronizeChatInputStateOperation(transaction: transaction, peerId: coreExecPeerId(arguments[0]), threadId: (arguments[1] as? Int).map { Int64($0) })
        case "remove":
            let peerId = coreExecPeerId(arguments[0])
            cloudChatAddRemoveMessagesOperation(transaction: transaction, peerId: peerId, threadId: nil, messageIds: (arguments[1] as! [Int]).map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32($0)) }, type: .forEveryone)
        case "viewed":
            _internal_addSynchronizeViewStoriesOperation(peerId: coreExecPeerId(arguments[0]), storyId: Int32(arguments[1] as! Int), transaction: transaction)
        case "filters":
            requestChatListFiltersSync(transaction: transaction, isPull: true)
        case "peerStories":
            _internal_addSynchronizePeerStoriesOperation(peerId: coreExecPeerId(arguments[0]), transaction: transaction)
        case "localization":
            addSynchronizeLocalizationUpdatesOperation(transaction: transaction)
        default:
            addSynchronizeEmojiKeywordsOperation(transaction: transaction, inputLanguageCode: arguments[0] as! String, languageCode: nil, fromVersion: nil)
        }
    }
}

private func startLoop(_ driver: CoreExecDriver, _ kind: String) {
    let postbox = driver.account.postbox
    let network = driver.network
    let manager = driver.manager!
    let accountPeerId = driver.account.peerId
    switch kind {
    case "pinned":
        driver.subscriptions.append(managedSynchronizePinnedChatsOperations(postbox: postbox, network: network, accountPeerId: accountPeerId, stateManager: manager, tag: OperationLogTags.SynchronizePinnedChats).start())
    case "pinnedSaved":
        driver.subscriptions.append(managedSynchronizePinnedChatsOperations(postbox: postbox, network: network, accountPeerId: accountPeerId, stateManager: manager, tag: OperationLogTags.SynchronizePinnedSavedChats).start())
    case "grouped":
        driver.subscriptions.append(managedSynchronizeGroupedPeersOperations(postbox: postbox, network: network, stateManager: manager).start())
    case "stickers":
        driver.subscriptions.append(managedSynchronizeInstalledStickerPacksOperations(postbox: postbox, network: network, stateManager: manager, namespace: .stickers).start())
    case "masks":
        driver.subscriptions.append(managedSynchronizeInstalledStickerPacksOperations(postbox: postbox, network: network, stateManager: manager, namespace: .masks).start())
    case "emoji":
        driver.subscriptions.append(managedSynchronizeInstalledStickerPacksOperations(postbox: postbox, network: network, stateManager: manager, namespace: .emoji).start())
    case "featured":
        driver.subscriptions.append(managedSynchronizeMarkFeaturedStickerPacksAsSeenOperations(postbox: postbox, network: network, stateManager: manager).start())
    case "savedStickers":
        driver.subscriptions.append(managedSynchronizeSavedStickersOperations(accountPeerId: accountPeerId, postbox: postbox, network: network, revalidationContext: MediaReferenceRevalidationContext(), stateManager: manager).start())
    case "savedGifs":
        driver.subscriptions.append(managedSynchronizeSavedGifsOperations(accountPeerId: accountPeerId, postbox: postbox, network: network, revalidationContext: MediaReferenceRevalidationContext(), stateManager: manager).start())
    case "recent":
        driver.subscriptions.append(managedSynchronizeRecentlyUsedMediaOperations(accountPeerId: accountPeerId, postbox: postbox, network: network, category: .stickers, revalidationContext: MediaReferenceRevalidationContext(), stateManager: manager).start())
    case "consume":
        driver.subscriptions.append(managedSynchronizeConsumeMessageContentOperations(postbox: postbox, network: network, stateManager: manager).start())
    case "drafts":
        driver.subscriptions.append(managedSynchronizeChatInputStateOperations(postbox: postbox, network: network, messageMediaPreuploadManager: MessageMediaPreuploadManager(), auxiliaryMethods: driver.account.auxiliaryMethods, stateManager: manager).start())
    case "remove":
        driver.subscriptions.append(managedCloudChatRemoveMessagesOperations(postbox: postbox, network: network, stateManager: manager).start())
    case "viewed":
        driver.subscriptions.append(managedSynchronizeViewStoriesOperations(postbox: postbox, network: network, stateManager: manager).start())
    case "filters":
        driver.subscriptions.append(managedChatListFilters(postbox: postbox, network: network, accountPeerId: accountPeerId, stateManager: manager).start())
    case "appLog":
        driver.subscriptions.append(managedSynchronizeAppLogEventsOperations(postbox: postbox, network: network, stateManager: manager).start())
    case "peerStories":
        driver.subscriptions.append(managedSynchronizePeerStoriesOperations(postbox: postbox, network: network, stateManager: manager).start())
    case "localization":
        driver.subscriptions.append(managedLocalizationUpdatesOperations(accountManager: driver.accountManager, postbox: postbox, network: network, stateManager: manager).start())
    default:
        driver.subscriptions.append(managedSynchronizeEmojiKeywordsOperations(postbox: postbox, network: network, stateManager: manager).start())
    }
}

private func operationLog(_ driver: CoreExecDriver, _ kind: String, _ peerId: PeerId) throws -> [Int] {
    try driver.transaction { transaction in
        var result: [Int] = []
        transaction.operationLogEnumerateEntries(peerId: peerId, tag: outboxTag(kind), { entry in
            result.append(Int(entry.tagLocalIndex))
            return true
        })
        return result
    }
}

private func performOutboxOp(_ driver: CoreExecDriver, _ action: [Any]) throws -> Bool {
    switch action[0] as! String {
    case "queue":
        try queueOperation(driver, action[1] as! String, Array(action.dropFirst(2)))
    case "loop":
        startLoop(driver, action[1] as! String)
    case "log":
        driver.observations.append(try operationLog(driver, action[1] as! String, coreExecPeerId(action[2])))
    case "waitLog":
        let kind = action[1] as! String
        let peerId = coreExecPeerId(action[2])
        let count = action[3] as! Int
        try driver.wait("\(kind) log \(count)") {
            (try? operationLog(driver, kind, peerId).count) == count
        }
    default:
        return false
    }
    return true
}

func observeLinkedCoreExecOutbox(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    appLogContext = nil
    return try runLinkedCoreExec(input, host: host, extra: performOutboxOp)
}
#endif
