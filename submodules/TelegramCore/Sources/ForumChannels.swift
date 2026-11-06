import Foundation
import SwiftSignalKit
import Postbox
internal import TelegramApi

public final class EngineMessageHistoryThread {
    public final class Info: Equatable, Codable {
        private enum CodingKeys: String, CodingKey {
            case title
            case icon
            case iconColor
        }
        
        public let title: String
        public let icon: Int64?
        public let iconColor: Int32
        
        public init(
            title: String,
            icon: Int64?,
            iconColor: Int32
        ) {
            self.title = title
            self.icon = icon
            self.iconColor = iconColor
        }
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.title = try container.decode(String.self, forKey: .title)
            self.icon = try container.decodeIfPresent(Int64.self, forKey: .icon)
            self.iconColor = try container.decodeIfPresent(Int32.self, forKey: .iconColor) ?? 0
        }
        
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(self.title, forKey: .title)
            try container.encodeIfPresent(self.icon, forKey: .icon)
            try container.encode(self.iconColor, forKey: .iconColor)
        }
        
        public static func ==(lhs: Info, rhs: Info) -> Bool {
            if lhs.title != rhs.title {
                return false
            }
            if lhs.icon != rhs.icon {
                return false
            }
            if lhs.iconColor != rhs.iconColor {
                return false
            }
            return true
        }
    }
}

public struct MessageHistoryThreadData: Codable, Equatable {
    private enum CodingKeys: CodingKey {
        case creationDate
        case isOwnedByMe
        case author
        case info
        case incomingUnreadCount
        case maxIncomingReadId
        case maxKnownMessageId
        case maxOutgoingReadId
        case isClosed
        case isHidden
        case notificationSettings
        case isMarkedUnread
        case isMessageFeeRemoved
    }
    
    public var creationDate: Int32
    public var isOwnedByMe: Bool
    public var author: PeerId
    public var info: EngineMessageHistoryThread.Info
    public var incomingUnreadCount: Int32
    public var isMarkedUnread: Bool
    public var maxIncomingReadId: Int32
    public var maxKnownMessageId: Int32
    public var maxOutgoingReadId: Int32
    public var isClosed: Bool
    public var isHidden: Bool
    public var notificationSettings: TelegramPeerNotificationSettings
    public var isMessageFeeRemoved: Bool
    
    public init(
        creationDate: Int32,
        isOwnedByMe: Bool,
        author: PeerId,
        info: EngineMessageHistoryThread.Info,
        incomingUnreadCount: Int32,
        isMarkedUnread: Bool,
        maxIncomingReadId: Int32,
        maxKnownMessageId: Int32,
        maxOutgoingReadId: Int32,
        isClosed: Bool,
        isHidden: Bool,
        notificationSettings: TelegramPeerNotificationSettings,
        isMessageFeeRemoved: Bool
    ) {
        self.creationDate = creationDate
        self.isOwnedByMe = isOwnedByMe
        self.author = author
        self.info = info
        self.incomingUnreadCount = incomingUnreadCount
        self.isMarkedUnread = isMarkedUnread
        self.maxIncomingReadId = maxIncomingReadId
        self.maxKnownMessageId = maxKnownMessageId
        self.maxOutgoingReadId = maxOutgoingReadId
        self.isClosed = isClosed
        self.isHidden = isHidden
        self.notificationSettings = notificationSettings
        self.isMessageFeeRemoved = isMessageFeeRemoved
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        self.creationDate = try container.decode(Int32.self, forKey: .creationDate)
        self.isOwnedByMe = try container.decodeIfPresent(Bool.self, forKey: .isOwnedByMe) ?? false
        self.author = try container.decode(PeerId.self, forKey: .author)
        self.info = try container.decode(EngineMessageHistoryThread.Info.self, forKey: .info)
        self.incomingUnreadCount = try container.decode(Int32.self, forKey: .incomingUnreadCount)
        self.isMarkedUnread = try container.decodeIfPresent(Bool.self, forKey: .isMarkedUnread) ?? false
        self.maxIncomingReadId = try container.decode(Int32.self, forKey: .maxIncomingReadId)
        self.maxKnownMessageId = try container.decode(Int32.self, forKey: .maxKnownMessageId)
        self.maxOutgoingReadId = try container.decode(Int32.self, forKey: .maxOutgoingReadId)
        self.isClosed = try container.decodeIfPresent(Bool.self, forKey: .isClosed) ?? false
        self.isHidden = try container.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
        self.notificationSettings = try container.decode(TelegramPeerNotificationSettings.self, forKey: .notificationSettings)
        self.isMessageFeeRemoved = try container.decodeIfPresent(Bool.self, forKey: .isMessageFeeRemoved) ?? false
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        
        try container.encode(self.creationDate, forKey: .creationDate)
        try container.encode(self.isOwnedByMe, forKey: .isOwnedByMe)
        try container.encode(self.author, forKey: .author)
        try container.encode(self.info, forKey: .info)
        try container.encode(self.incomingUnreadCount, forKey: .incomingUnreadCount)
        try container.encode(self.isMarkedUnread, forKey: .isMarkedUnread)
        try container.encode(self.maxIncomingReadId, forKey: .maxIncomingReadId)
        try container.encode(self.maxKnownMessageId, forKey: .maxKnownMessageId)
        try container.encode(self.maxOutgoingReadId, forKey: .maxOutgoingReadId)
        try container.encode(self.isClosed, forKey: .isClosed)
        try container.encode(self.isHidden, forKey: .isHidden)
        try container.encode(self.notificationSettings, forKey: .notificationSettings)
        try container.encode(self.isMessageFeeRemoved, forKey: .isMessageFeeRemoved)
    }
}

extension StoredMessageHistoryThreadInfo {
    init?(_ data: MessageHistoryThreadData) {
        guard let entry = CodableEntry(data) else {
            return nil
        }
        var mutedUntil: Int32?
        switch data.notificationSettings.muteState {
        case let .muted(until):
            mutedUntil = until
        case .unmuted, .default:
            break
        }
        self.init(data: entry, summary: Summary(
            totalUnreadCount: data.incomingUnreadCount,
            isMarkedUnread: data.isMarkedUnread,
            mutedUntil: mutedUntil,
            maxOutgoingReadId: data.maxOutgoingReadId
        ))
    }
}

struct StoreMessageHistoryThreadData {
    var data: MessageHistoryThreadData
    var topMessageId: Int32
    var unreadMentionCount: Int32
    var unreadReactionCount: Int32
    var unreadPollVoteCount: Int32
}

struct PeerThreadCombinedState: Equatable, Codable {
    var validIndexBoundary: StoredPeerThreadCombinedState.Index?
    
    init(validIndexBoundary: StoredPeerThreadCombinedState.Index?) {
        self.validIndexBoundary = validIndexBoundary
    }
}

extension StoredPeerThreadCombinedState {
    init?(_ state: PeerThreadCombinedState) {
        guard let entry = CodableEntry(state) else {
            return nil
        }
        self.init(data: entry, validIndexBoundary: state.validIndexBoundary)
    }
}

public enum CreateForumChannelTopicError {
    case generic
}

func _internal_createForumChannelTopic(account: Account, peerId: PeerId, title: String, iconColor: Int32, iconFileId: Int64?) -> Signal<Int64, CreateForumChannelTopicError> {
    return _internal_createForumChannelTopic(postbox: account.postbox, network: account.network, stateManager: account.stateManager, accountPeerId: account.peerId, peerId: peerId, title: title, iconColor: iconColor, iconFileId: iconFileId, isTitleMissing: false)
}
    
func _internal_createForumChannelTopic(postbox: Postbox, network: Network, stateManager: AccountStateManager, accountPeerId: PeerId, peerId: PeerId, title: String, iconColor: Int32, iconFileId: Int64?, isTitleMissing: Bool) -> Signal<Int64, CreateForumChannelTopicError> {
    return postbox.transaction { transaction -> Peer? in
        return transaction.getPeer(peerId)
    }
    |> castError(CreateForumChannelTopicError.self)
    |> mapToSignal { peer -> Signal<Int64, CreateForumChannelTopicError> in
        guard let peer = peer else {
            return .fail(.generic)
        }
        guard let inputPeer = apiInputPeer(peer) else {
            return .fail(.generic)
        }
        var flags: Int32 = 0
        if iconFileId != nil {
            flags |= (1 << 3)
        }
        flags |= (1 << 0)
        if isTitleMissing {
            flags |= (1 << 4)
        }
        return network.request(Api.functions.messages.createForumTopic(
            flags: flags,
            peer: inputPeer,
            title: title,
            iconColor: iconColor,
            iconEmojiId: iconFileId,
            randomId: Int64.random(in: Int64.min ..< Int64.max),
            sendAs: nil
        ))
        |> mapError { _ -> CreateForumChannelTopicError in
            return .generic
        }
        |> mapToSignal { result -> Signal<Int64, CreateForumChannelTopicError> in
            stateManager.addUpdates(result)
            
            var topicId: Int64?
            topicId = nil
            for update in result.allUpdates {
                switch update {
                case let .updateNewChannelMessage(updateNewChannelMessageData):
                    let (message, _, _) = (updateNewChannelMessageData.message, updateNewChannelMessageData.pts, updateNewChannelMessageData.ptsCount)
                    if let message = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: peer.isForum) {
                        if case let .Id(id) = message.id {
                            topicId = Int64(id.id)
                        }
                    }
                case let .updateNewMessage(updateNewMessageData):
                    let (message, _, _) = (updateNewMessageData.message, updateNewMessageData.pts, updateNewMessageData.ptsCount)
                    if let message = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: peer.isForum) {
                        if case let .Id(id) = message.id {
                            topicId = Int64(id.id)
                        }
                    }
                default:
                    break
                }
            }
            
            if let topicId {
                return postbox.transaction { transaction -> Void in
                    transaction.removeHole(peerId: peerId, threadId: topicId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
                }
                |> castError(CreateForumChannelTopicError.self)
                |> mapToSignal { _ -> Signal<Int64, CreateForumChannelTopicError> in
                    return resolveForumThreads(accountPeerId: accountPeerId, postbox: postbox, source: .network(network), additionalPeers: AccumulatedPeers(), ids: [PeerAndBoundThreadId(peerId: peerId, threadId: topicId)])
                    |> castError(CreateForumChannelTopicError.self)
                    |> map { _ -> Int64 in
                        return topicId
                    }
                }
            } else {
                return .fail(.generic)
            }
        }
    }
}

public enum FetchForumChannelTopicResult {
    case progress
    case result(EngineMessageHistoryThread.Info?)
}

func _internal_fetchForumChannelTopic(account: Account, peerId: PeerId, threadId: Int64) -> Signal<FetchForumChannelTopicResult, NoError> {
    return account.postbox.transaction { transaction -> (info: EngineMessageHistoryThread.Info?, inputChannel: Api.InputChannel?) in
        if let data = transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadId)?.data.get(MessageHistoryThreadData.self) {
            return (data.info, nil)
        } else {
            return (nil, transaction.getPeer(peerId).flatMap(apiInputChannel))
        }
    }
    |> mapToSignal { info, _ -> Signal<FetchForumChannelTopicResult, NoError> in
        if let info = info {
            return .single(.result(info))
        } else {
            return .single(.progress) |> then(resolveForumThreads(accountPeerId: account.peerId, postbox: account.postbox, source: .network(account.network), additionalPeers: AccumulatedPeers(), ids: [PeerAndBoundThreadId(peerId: peerId, threadId: threadId)])
            |> mapToSignal { _ -> Signal<FetchForumChannelTopicResult, NoError> in
                return account.postbox.transaction { transaction -> FetchForumChannelTopicResult in
                    if let data = transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadId)?.data.get(MessageHistoryThreadData.self) {
                        return .result(data.info)
                    } else {
                        return .result(nil)
                    }
                }
            })
        }
    }
}

public enum EditForumChannelTopicError {
    case generic
}

func _internal_editForumChannelTopic(account: Account, peerId: PeerId, threadId: Int64, title: String, iconFileId: Int64?) -> Signal<Never, EditForumChannelTopicError> {
    return account.postbox.transaction { transaction -> Api.InputPeer? in
        return transaction.getPeer(peerId).flatMap(apiInputPeer)
    }
    |> castError(EditForumChannelTopicError.self)
    |> mapToSignal { inputPeer -> Signal<Never, EditForumChannelTopicError> in
        guard let inputPeer else {
            return .fail(.generic)
        }
        var flags: Int32 = 0
        flags |= (1 << 0)
        if threadId != 1 {
            flags |= (1 << 1)
        }
        
        return account.network.request(Api.functions.messages.editForumTopic(
            flags: flags,
            peer: inputPeer,
            topicId: Int32(clamping: threadId),
            title: title,
            iconEmojiId: threadId == 1 ? nil : iconFileId ?? 0,
            closed: nil,
            hidden: nil
        ))
        |> mapError { _ -> EditForumChannelTopicError in
            return .generic
        }
        |> mapToSignal { result -> Signal<Never, EditForumChannelTopicError> in
            account.stateManager.addUpdates(result)
            
            return account.postbox.transaction { transaction -> Void in
                if let initialData = transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadId)?.data.get(MessageHistoryThreadData.self) {
                    var data = initialData
                    
                    data.info = EngineMessageHistoryThread.Info(title: title, icon: iconFileId, iconColor: data.info.iconColor)
                    
                    if data != initialData {
                        if let entry = StoredMessageHistoryThreadInfo(data) {
                            transaction.setMessageHistoryThreadInfo(peerId: peerId, threadId: threadId, info: entry)
                        }
                    }
                }
            }
            |> castError(EditForumChannelTopicError.self)
            |> ignoreValues
        }
    }
}

func _internal_setForumChannelTopicClosed(account: Account, id: EnginePeer.Id, threadId: Int64, isClosed: Bool) -> Signal<Never, EditForumChannelTopicError> {
    return account.postbox.transaction { transaction -> Api.InputPeer? in
        return transaction.getPeer(id).flatMap(apiInputPeer)
    }
    |> castError(EditForumChannelTopicError.self)
    |> mapToSignal { inputPeer -> Signal<Never, EditForumChannelTopicError> in
        guard let inputPeer else {
            return .fail(.generic)
        }
        var flags: Int32 = 0
        flags |= (1 << 2)

        return account.network.request(Api.functions.messages.editForumTopic(
            flags: flags,
            peer: inputPeer,
            topicId: Int32(clamping: threadId),
            title: nil,
            iconEmojiId: nil,
            closed: isClosed ? .boolTrue : .boolFalse,
            hidden: nil
        ))
        |> mapError { _ -> EditForumChannelTopicError in
            return .generic
        }
        |> mapToSignal { result -> Signal<Never, EditForumChannelTopicError> in
            account.stateManager.addUpdates(result)
            
            return account.postbox.transaction { transaction -> Void in
                if let initialData = transaction.getMessageHistoryThreadInfo(peerId: id, threadId: threadId)?.data.get(MessageHistoryThreadData.self) {
                    var data = initialData
                    
                    data.isClosed = isClosed
                    if !isClosed && threadId == 1 {
                        data.isHidden = false
                    }
                    
                    if data != initialData {
                        if let entry = StoredMessageHistoryThreadInfo(data) {
                            transaction.setMessageHistoryThreadInfo(peerId: id, threadId: threadId, info: entry)
                        }
                    }
                }
            }
            |> castError(EditForumChannelTopicError.self)
            |> ignoreValues
        }
    }
}

func _internal_setForumChannelTopicHidden(account: Account, id: EnginePeer.Id, threadId: Int64, isHidden: Bool) -> Signal<Never, EditForumChannelTopicError> {
    guard threadId == 1 else {
        return .fail(.generic)
    }
    return account.postbox.transaction { transaction -> Api.InputPeer? in
        if let initialData = transaction.getMessageHistoryThreadInfo(peerId: id, threadId: threadId)?.data.get(MessageHistoryThreadData.self) {
            var data = initialData
            
            data.isHidden = isHidden
            
            if data != initialData {
                if let entry = StoredMessageHistoryThreadInfo(data) {
                    transaction.setMessageHistoryThreadInfo(peerId: id, threadId: threadId, info: entry)
                }
            }
        }
        
        return transaction.getPeer(id).flatMap(apiInputPeer)
    }
    |> castError(EditForumChannelTopicError.self)
    |> mapToSignal { inputPeer -> Signal<Never, EditForumChannelTopicError> in
        guard let inputPeer else {
            return .fail(.generic)
        }
        var flags: Int32 = 0
        flags |= (1 << 3)
        
        return account.network.request(Api.functions.messages.editForumTopic(
            flags: flags,
            peer: inputPeer,
            topicId: Int32(clamping: threadId),
            title: nil,
            iconEmojiId: nil,
            closed: nil,
            hidden: isHidden ? .boolTrue : .boolFalse
        ))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.Updates?, NoError> in
            return .single(nil)
        }
        |> mapError { _ -> EditForumChannelTopicError in
        }
        |> mapToSignal { result -> Signal<Never, EditForumChannelTopicError> in
            if let result = result {
                account.stateManager.addUpdates(result)
            }
            
            return account.postbox.transaction { transaction -> Void in
                if let initialData = transaction.getMessageHistoryThreadInfo(peerId: id, threadId: threadId)?.data.get(MessageHistoryThreadData.self) {
                    var data = initialData
                    
                    data.isHidden = isHidden
                    
                    if data != initialData {
                        if let entry = StoredMessageHistoryThreadInfo(data) {
                            transaction.setMessageHistoryThreadInfo(peerId: id, threadId: threadId, info: entry)
                        }
                    }
                }
            }
            |> castError(EditForumChannelTopicError.self)
            |> ignoreValues
        }
    }
}

public enum SetForumChannelTopicPinnedError {
    case generic
    case limitReached(Int)
}

/// The saved chats' pinned order set here (a pin, an unpin or a reorder of the account's saved chats): stored, and queued
/// for the pinned saved chats' sync, its base the order before it (the truth-server plan's decision 7; owner, 2026-11-03:
/// "Fix the loop, both paths (Recommended)"). The sync merges it three-way with the server's order and sends the result,
/// asking a transient error again, as the root list's pins go. It was sent here as the app's whole list
/// (`reorderPinnedSavedDialogs` with `force`), the change's only carrier: a failed request left it unsent, and one sent
/// before the app was told a pin made elsewhere unpinned that chat on the server (the truth server's pinned saved chats;
/// a recommended option taken under the owner's standing instruction of 2026-11-05).
func _internal_setSavedChatsPinnedThreads(postbox: Postbox, network: Network, accountPeerId: PeerId, threadIds: [Int64]) -> Signal<Never, SetForumChannelTopicPinnedError> {
    return postbox.transaction { transaction -> Void in
        addSynchronizePinnedSavedChatsOperation(transaction: transaction, accountPeerId: accountPeerId)
        transaction.setPeerPinnedThreads(peerId: accountPeerId, threadIds: threadIds)
    }
    |> castError(SetForumChannelTopicPinnedError.self)
    |> ignoreValues
}

func _internal_setForumChannelPinnedTopics(account: Account, id: EnginePeer.Id, threadIds: [Int64]) -> Signal<Never, SetForumChannelTopicPinnedError> {
    if id == account.peerId {
        return _internal_setSavedChatsPinnedThreads(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, threadIds: threadIds)
    } else {
        return account.postbox.transaction { transaction -> Api.InputPeer? in
            guard let inputChannel = transaction.getPeer(id).flatMap(apiInputPeer) else {
                return nil
            }
            
            transaction.setPeerPinnedThreads(peerId: id, threadIds: threadIds)
            
            return inputChannel
        }
        |> castError(SetForumChannelTopicPinnedError.self)
        |> mapToSignal { inputPeer -> Signal<Never, SetForumChannelTopicPinnedError> in
            guard let inputPeer else {
                return .fail(.generic)
            }
            
            return account.network.request(Api.functions.messages.reorderPinnedForumTopics(
                flags: 1 << 0,
                peer: inputPeer,
                order: threadIds.map(Int32.init(clamping:))
            ))
            |> mapError { _ -> SetForumChannelTopicPinnedError in
                return .generic
            }
            |> mapToSignal { result -> Signal<Never, SetForumChannelTopicPinnedError> in
                account.stateManager.addUpdates(result)
                
                return .complete()
            }
        }
    }
}

func _internal_setChannelForumMode(postbox: Postbox, network: Network, stateManager: AccountStateManager, peerId: PeerId, isForum: Bool, displayForumAsTabs: Bool, displayForumAsSidebar: Bool) -> Signal<Never, NoError> {
    return postbox.transaction { transaction -> Api.InputChannel? in
        return transaction.getPeer(peerId).flatMap(apiInputChannel)
    }
    |> mapToSignal { inputChannel -> Signal<Never, NoError> in
        guard let inputChannel = inputChannel else {
            return .complete()
        }
        return network.request(Api.functions.channels.toggleForum(channel: inputChannel, enabled: isForum ? .boolTrue : .boolFalse, tabs: displayForumAsTabs ? .boolTrue : .boolFalse, sidebar: displayForumAsSidebar ? .boolTrue : .boolFalse))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.Updates?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { result -> Signal<Never, NoError> in
            guard let result = result else {
                return .complete()
            }
            stateManager.addUpdates(result)
            
            return .complete()
        }
    }
}

/// A topic's whole record from the server, written over the stored one (both paths): while the stored record has read
/// further than the server's (a local read whose push has not landed yet, or a read that arrived by update while the
/// request was in flight), its incoming read id, unread count and unread mark stay, as `readStateKeepingLocalMark` keeps
/// a chat's; everything else is the server's. Every writer of a topic's whole record from a server answer goes through it
/// (the topic-list pages and the channel's topic reset, `.ResetForumTopic`, the fetched topics and monoforum dialogs, the
/// chat-list page, the account reset), so a topic's local read never goes down (M6's forum-topic read fixes).
func messageHistoryThreadDataKeepingLocalRead(stored: MessageHistoryThreadData?, server: MessageHistoryThreadData) -> MessageHistoryThreadData {
    guard let stored, stored.maxIncomingReadId > server.maxIncomingReadId else {
        return server
    }
    var merged = server
    merged.maxIncomingReadId = stored.maxIncomingReadId
    merged.incomingUnreadCount = stored.incomingUnreadCount
    merged.isMarkedUnread = stored.isMarkedUnread
    return merged
}

/// The stored record of a topic, read for `messageHistoryThreadDataKeepingLocalRead`.
func storedMessageHistoryThreadData(transaction: Transaction, peerId: PeerId, threadId: Int64) -> MessageHistoryThreadData? {
    return transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadId)?.data.get(MessageHistoryThreadData.self)
}

/// A topic's record as a page has it, merged over the stored one (M5c's L-5, the core path): the local read kept
/// (`messageHistoryThreadDataKeepingLocalRead`), and the outgoing read id and the top known id never go down either.
/// Everything else is the page's.
func mergedMessageHistoryThreadData(stored: MessageHistoryThreadData?, page: MessageHistoryThreadData) -> MessageHistoryThreadData {
    guard let stored else {
        return page
    }
    var merged = messageHistoryThreadDataKeepingLocalRead(stored: stored, server: page)
    merged.maxOutgoingReadId = max(stored.maxOutgoingReadId, page.maxOutgoingReadId)
    merged.maxKnownMessageId = max(stored.maxKnownMessageId, page.maxKnownMessageId)
    return merged
}

/// A topic-list page written on the core path (the topic lists' machine's commit, M5c): as
/// `applyLoadMessageHistoryThreadsResults` writes it, but its messages go through the recent deletions and edits (D2, as
/// a history fill's), each topic's record is merged over the stored one (`mergedMessageHistoryThreadData`), and the
/// topics its confirmation found deleted (`removed`) are removed first: their records, and for the account's saved
/// messages their cloud messages too (a saved dialog is listed while any message of it is stored, its record being
/// automatic; the server confirmed it has none).
func applyLoadMessageHistoryThreadsResultMerging(accountPeerId: PeerId, transaction: Transaction, result: LoadMessageHistoryThreadsResult, removed: [Int64], fetchStartedAt: Double) {
    let parsedPeers = AccumulatedPeers(transaction: transaction, chats: result.chats, users: result.users)
    updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
    
    for threadId in removed {
        transaction.setMessageHistoryThreadInfo(peerId: result.peerId, threadId: threadId, info: nil)
    }
    if result.peerId == accountPeerId && !removed.isEmpty {
        // By id, not `clearHistory(threadId:)`, which also removes every hole of the whole chat: the saved messages' other
        // dialogs not yet loaded would never be asked for again (found by the topic lists' truth sessions).
        let removedThreads = Set(removed)
        var ids: [MessageId] = []
        transaction.withAllMessages(peerId: result.peerId, namespace: Namespaces.Message.Cloud, { message in
            if let threadId = message.threadId, removedThreads.contains(threadId) {
                ids.append(message.id)
            }
            return true
        })
        transaction.deleteMessages(ids, forEachMedia: nil)
    }
    
    let notDeleted = fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: result.messages, logTag: "TopicList", logPrefix: "topic-list page")
    let messages = fetchedMessagesWithRecentEdits(transaction: transaction, messages: notDeleted, since: fetchStartedAt, logTag: "TopicList", logPrefix: "topic-list page")
    let _ = InternalAccountState.addMessages(transaction: transaction, messages: messages, location: .Random)
    
    for item in result.items {
        let info: StoredMessageHistoryThreadInfo?
        if let data = item.data {
            let stored = transaction.getMessageHistoryThreadInfo(peerId: result.peerId, threadId: item.threadId)?.data.get(MessageHistoryThreadData.self)
            info = StoredMessageHistoryThreadInfo(mergedMessageHistoryThreadData(stored: stored, page: data))
        } else {
            info = telegramPostboxSeedConfiguration.automaticThreadIndexInfo(result.peerId, item.threadId)
        }
        guard let info else {
            continue
        }
        
        transaction.setMessageHistoryThreadInfo(peerId: result.peerId, threadId: item.threadId, info: info)
        
        transaction.replaceMessageTagSummary(peerId: result.peerId, threadId: item.threadId, tagMask: .unseenPersonalMessage, namespace: Namespaces.Message.Cloud, customTag: nil, count: item.unreadMentionsCount, maxId: item.topMessage)
        transaction.replaceMessageTagSummary(peerId: result.peerId, threadId: item.threadId, tagMask: .unseenReaction, namespace: Namespaces.Message.Cloud, customTag: nil, count: item.unreadReactionsCount, maxId: item.topMessage)
        transaction.replaceMessageTagSummary(peerId: result.peerId, threadId: item.threadId, tagMask: .unseenPollVote, namespace: Namespaces.Message.Cloud, customTag: nil, count: item.unreadPollVoteCount, maxId: item.topMessage)
        
        for message in messages {
            if message.id.peerId == result.peerId && message.threadId == item.threadId {
                if case let .Id(messageId) = message.id {
                    for media in message.media {
                        if let action = media as? TelegramMediaAction {
                            if case .topicCreated = action.action {
                                transaction.removeHole(peerId: messageId.peerId, threadId: item.threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... messageId.id)
                            }
                        }
                    }
                }
            }
        }
    }
    
    if let pinnedThreadIds = result.pinnedThreadIds {
        if result.peerId == accountPeerId {
            // The saved chats' order: a local pin still queued is kept (decision 7, "keep local, re-base").
            setServerSavedChatsPinnedThreads(transaction: transaction, accountPeerId: accountPeerId, server: pinnedThreadIds)
        } else {
            transaction.setPeerPinnedThreads(peerId: result.peerId, threadIds: pinnedThreadIds)
        }
    }
    
    if let entry = StoredPeerThreadCombinedState(result.combinedState) {
        transaction.setPeerThreadCombinedState(peerId: result.peerId, state: entry)
    }
}

struct LoadMessageHistoryThreadsResult {
    struct Item {
        var threadId: Int64
        var data: MessageHistoryThreadData?
        var topMessage: Int32
        var unreadMentionsCount: Int32
        var unreadReactionsCount: Int32
        var unreadPollVoteCount: Int32
        var index: StoredPeerThreadCombinedState.Index?
        var threadPeer: Peer?
        
        init(
            threadId: Int64,
            data: MessageHistoryThreadData?,
            topMessage: Int32,
            unreadMentionsCount: Int32,
            unreadReactionsCount: Int32,
            unreadPollVoteCount: Int32,
            index: StoredPeerThreadCombinedState.Index,
            threadPeer: Peer?
        ) {
            self.threadId = threadId
            self.data = data
            self.topMessage = topMessage
            self.unreadMentionsCount = unreadMentionsCount
            self.unreadReactionsCount = unreadReactionsCount
            self.unreadPollVoteCount = unreadPollVoteCount
            self.index = index
            self.threadPeer = threadPeer
        }
    }
    
    var peerId: PeerId
    var items: [Item]
    var pinnedThreadIds: [Int64]?
    var combinedState: PeerThreadCombinedState
    var messages: [StoreMessage]
    var users: [Api.User]
    var chats: [Api.Chat]
    /// A forum page's pts (`messages.forumTopics`): the old path drops it; the core path gives it to the channel machine
    /// (M5c's L-7).
    var pts: Int32?
    
    init(
        peerId: PeerId,
        items: [Item],
        messages: [StoreMessage],
        pinnedThreadIds: [Int64]?,
        combinedState: PeerThreadCombinedState,
        users: [Api.User],
        chats: [Api.Chat],
        pts: Int32? = nil
    ) {
        self.peerId = peerId
        self.items = items
        self.messages = messages
        self.pinnedThreadIds = pinnedThreadIds
        self.combinedState = combinedState
        self.users = users
        self.chats = chats
        self.pts = pts
    }
}

enum LoadMessageHistoryThreadsError {
    case generic
}

public func _internal_fillSavedMessageHistory(accountPeerId: PeerId, postbox: Postbox, network: Network) -> Signal<Never, NoError> {
    enum PassResult {
        case restart
    }
    let fillSignal = (postbox.transaction { transaction -> Range<Int>? in
        let holes = transaction.getHoles(peerId: accountPeerId, namespace: Namespaces.Message.Cloud)
        return holes.rangeView.last
    }
    |> castError(PassResult.self)
    |> mapToSignal { range -> Signal<Never, PassResult> in
        if let range {
            return fetchMessageHistoryHole(
                accountPeerId: accountPeerId,
                source: .network(network),
                postbox: postbox,
                peerInput: .direct(peerId: accountPeerId, threadId: nil),
                namespace: Namespaces.Message.Cloud,
                direction: .range(
                    start: MessageId(peerId: accountPeerId, namespace: Namespaces.Message.Cloud, id: Int32(range.upperBound) - 1),
                    end: MessageId(peerId: accountPeerId, namespace: Namespaces.Message.Cloud, id: Int32(range.lowerBound) - 1)
                ),
                space: .everywhere,
                count: 100
            )
            |> ignoreValues
            |> castError(PassResult.self)
            |> then(.fail(.restart))
        } else {
            return .complete()
        }
    })
    |> restartIfError
    
    let applySignal = postbox.transaction { transaction -> Void in
        var topMessages: [Int64: Message] = [:]
        transaction.scanTopMessages(peerId: accountPeerId, namespace: Namespaces.Message.Cloud, limit: 100000, { message in
            if let threadId = message.threadId {
                if let current = topMessages[threadId] {
                    if current.id < message.id {
                        topMessages[threadId] = message
                    }
                } else {
                    topMessages[threadId] = message
                }
            }
            
            return true
        })
        
        
        var items: [LoadMessageHistoryThreadsResult.Item] = []
        for message in topMessages.values.sorted(by: { $0.id > $1.id }) {
            guard let threadId = message.threadId else {
                continue
            }
            items.append(LoadMessageHistoryThreadsResult.Item(
                threadId: threadId,
                data: MessageHistoryThreadData(
                    creationDate: 0,
                    isOwnedByMe: true,
                    author: accountPeerId,
                    info: EngineMessageHistoryThread.Info(title: "", icon: nil, iconColor: 0),
                    incomingUnreadCount: 0,
                    isMarkedUnread: false,
                    maxIncomingReadId: 0,
                    maxKnownMessageId: 0,
                    maxOutgoingReadId: 0,
                    isClosed: false,
                    isHidden: false,
                    notificationSettings: TelegramPeerNotificationSettings.defaultSettings,
                    isMessageFeeRemoved: false
                ),
                topMessage: message.id.id,
                unreadMentionsCount: 0,
                unreadReactionsCount: 0,
                unreadPollVoteCount: 0,
                index: StoredPeerThreadCombinedState.Index(timestamp: message.timestamp, threadId: threadId, messageId: message.id.id),
                threadPeer: nil
            ))
        }
        
        let result = LoadMessageHistoryThreadsResult(
            peerId: accountPeerId,
            items: items,
            messages: [],
            pinnedThreadIds: nil,
            combinedState: PeerThreadCombinedState(validIndexBoundary: StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)),
            users: [],
            chats: []
        )
        
        applyLoadMessageHistoryThreadsResults(accountPeerId: accountPeerId, transaction: transaction, results: [result])
    }
    |> ignoreValues
    
    return fillSignal
    |> then(applySignal)
}

func _internal_requestMessageHistoryThreads(accountPeerId: PeerId, postbox: Postbox, network: Network, peerId: PeerId, query: String?, offsetIndex: StoredPeerThreadCombinedState.Index?, limit: Int) -> Signal<LoadMessageHistoryThreadsResult, LoadMessageHistoryThreadsError> {
    return postbox.transaction { transaction -> Peer? in
        return transaction.getPeer(peerId)
    }
    |> castError(LoadMessageHistoryThreadsError.self)
    |> mapToSignal { peer -> Signal<LoadMessageHistoryThreadsResult, LoadMessageHistoryThreadsError> in
        guard let peer else {
            return .fail(.generic)
        }
        
        var isSavedThreads = false
        if peer.id == accountPeerId {
            isSavedThreads = true
        } else if let channel = peer as? TelegramChannel, channel.flags.contains(.isMonoforum) {
            isSavedThreads = true
        }
        
        if isSavedThreads {
            var flags: Int32 = 0
            flags = 0
            
            var offsetDate: Int32 = 0
            var offsetId: Int32 = 0
            var offsetPeer: Api.InputPeer = .inputPeerEmpty
            if let offsetIndex = offsetIndex {
                offsetDate = offsetIndex.timestamp
                offsetId = offsetIndex.messageId
                offsetPeer = .inputPeerEmpty
            }

            var parentPeer: Api.InputPeer?
            if peerId != accountPeerId {
                guard let inputChannel = apiInputPeer(peer) else {
                    return .fail(.generic)
                }
                flags |= 1 << 1
                parentPeer = inputChannel
            }

            let signal: Signal<LoadMessageHistoryThreadsResult, LoadMessageHistoryThreadsError> = network.request(Api.functions.messages.getSavedDialogs(
                flags: flags,
                parentPeer: parentPeer,
                offsetDate: offsetDate,
                offsetId: offsetId,
                offsetPeer: offsetPeer,
                limit: Int32(limit),
                hash: 0
            ))
            |> `catch` { error -> Signal<Api.messages.SavedDialogs, LoadMessageHistoryThreadsError> in
                if error.errorDescription == "SAVED_DIALOGS_UNSUPPORTED" {
                    // The peer has no saved dialogs to list: an empty last page, so the list is complete. It answered
                    // `.never()`, which left the fill, and a channel's topic reset combined with it, waiting for ever
                    // (M5c's L-1).
                    return .single(.savedDialogs(.init(dialogs: [], messages: [], chats: [], users: [])))
                } else {
                    return .fail(.generic)
                }
            }
            |> mapToSignal { result -> Signal<LoadMessageHistoryThreadsResult, LoadMessageHistoryThreadsError> in
                switch result {
                case let .savedDialogs(savedDialogsData):
                    let (dialogs, messages, chats, users) = (savedDialogsData.dialogs, savedDialogsData.messages, savedDialogsData.chats, savedDialogsData.users)
                    var items: [LoadMessageHistoryThreadsResult.Item] = []
                    var pinnedIds: [Int64] = []
                    
                    let addedMessages = messages.compactMap { message -> StoreMessage? in
                        return StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: false)
                    }
                    
                    var minIndex: StoredPeerThreadCombinedState.Index?
                    
                    for dialog in dialogs {
                        switch dialog {
                        case let .savedDialog(savedDialogData):
                            let (flags, peer, topMessage) = (savedDialogData.flags, savedDialogData.peer, savedDialogData.topMessage)
                            if (flags & (1 << 2)) != 0 {
                                pinnedIds.append(peer.peerId.toInt64())
                            }
                            
                            let data = MessageHistoryThreadData(
                                creationDate: 0,
                                isOwnedByMe: true,
                                author: peer.peerId,
                                info: EngineMessageHistoryThread.Info(
                                    title: "",
                                    icon: nil,
                                    iconColor: 0
                                ),
                                incomingUnreadCount: 0,
                                isMarkedUnread: false,
                                maxIncomingReadId: 0,
                                maxKnownMessageId: topMessage,
                                maxOutgoingReadId: 0,
                                isClosed: false,
                                isHidden: false,
                                notificationSettings: TelegramPeerNotificationSettings.defaultSettings,
                                isMessageFeeRemoved: false
                            )
                            
                            var topTimestamp: Int32 = 1
                            for message in addedMessages {
                                if message.id.peerId == peerId && message.threadId == peer.peerId.toInt64() {
                                    topTimestamp = max(topTimestamp, message.timestamp)
                                }
                            }
                            
                            let topicIndex = StoredPeerThreadCombinedState.Index(timestamp: topTimestamp, threadId: peer.peerId.toInt64(), messageId: topMessage)
                            if let minIndexValue = minIndex {
                                if topicIndex < minIndexValue {
                                    minIndex = topicIndex
                                }
                            } else {
                                minIndex = topicIndex
                            }
                            
                            var threadPeer: Peer?
                            for user in users {
                                if user.peerId == peer.peerId {
                                    threadPeer = TelegramUser(user: user)
                                    break
                                }
                            }
                            
                            items.append(LoadMessageHistoryThreadsResult.Item(
                                threadId: peer.peerId.toInt64(),
                                data: data,
                                topMessage: topMessage,
                                unreadMentionsCount: 0,
                                unreadReactionsCount: 0,
                                unreadPollVoteCount: 0,
                                index: topicIndex,
                                threadPeer: threadPeer
                            ))
                        case let .monoForumDialog(monoForumDialogData):
                            let (flags, peer, topMessage, readInboxMaxId, readOutboxMaxId, unreadCount, unreadReactionsCount) = (monoForumDialogData.flags, monoForumDialogData.peer, monoForumDialogData.topMessage, monoForumDialogData.readInboxMaxId, monoForumDialogData.readOutboxMaxId, monoForumDialogData.unreadCount, monoForumDialogData.unreadReactionsCount)
                            let isMarkedUnread = (flags & (1 << 3)) != 0
                            let data = MessageHistoryThreadData(
                                creationDate: 0,
                                isOwnedByMe: true,
                                author: accountPeerId,
                                info: EngineMessageHistoryThread.Info(
                                    title: "",
                                    icon: nil,
                                    iconColor: 0
                                ),
                                incomingUnreadCount: unreadCount,
                                isMarkedUnread: isMarkedUnread,
                                maxIncomingReadId: readInboxMaxId,
                                maxKnownMessageId: topMessage,
                                maxOutgoingReadId: readOutboxMaxId,
                                isClosed: false,
                                isHidden: false,
                                notificationSettings: TelegramPeerNotificationSettings.defaultSettings,
                                isMessageFeeRemoved: (flags & (1 << 4)) != 0
                            )
                            
                            var topTimestamp: Int32 = 1
                            for message in addedMessages {
                                if message.id.peerId == peerId && message.threadId == peer.peerId.toInt64() {
                                    topTimestamp = max(topTimestamp, message.timestamp)
                                }
                            }
                            
                            let topicIndex = StoredPeerThreadCombinedState.Index(timestamp: topTimestamp, threadId: peer.peerId.toInt64(), messageId: topMessage)
                            if let minIndexValue = minIndex {
                                if topicIndex < minIndexValue {
                                    minIndex = topicIndex
                                }
                            } else {
                                minIndex = topicIndex
                            }
                            
                            var threadPeer: Peer?
                            for user in users {
                                if user.peerId == peer.peerId {
                                    threadPeer = TelegramUser(user: user)
                                    break
                                }
                            }
                            
                            items.append(LoadMessageHistoryThreadsResult.Item(
                                threadId: peer.peerId.toInt64(),
                                data: data,
                                topMessage: topMessage,
                                unreadMentionsCount: 0,
                                unreadReactionsCount: unreadReactionsCount,
                                unreadPollVoteCount: 0,
                                index: topicIndex,
                                threadPeer: threadPeer
                            ))
                        }
                    }
                    
                    var pinnedThreadIds: [Int64]?
                    if offsetIndex == nil {
                        pinnedThreadIds = pinnedIds
                    }
                    
                    var nextIndex: StoredPeerThreadCombinedState.Index
                    if dialogs.count != 0 {
                        nextIndex = minIndex ?? StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
                    } else {
                        nextIndex = StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
                    }
                    if let offsetIndex = offsetIndex, nextIndex == offsetIndex {
                        nextIndex = StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
                    }
                    
                    let combinedState = PeerThreadCombinedState(validIndexBoundary: nextIndex)
                    
                    return .single(LoadMessageHistoryThreadsResult(
                        peerId: peerId,
                        items: items,
                        messages: addedMessages,
                        pinnedThreadIds: pinnedThreadIds,
                        combinedState: combinedState,
                        users: users,
                        chats: chats
                    ))
                case let .savedDialogsSlice(savedDialogsSliceData):
                    let (dialogs, messages, chats, users) = (savedDialogsSliceData.dialogs, savedDialogsSliceData.messages, savedDialogsSliceData.chats, savedDialogsSliceData.users)
                    var items: [LoadMessageHistoryThreadsResult.Item] = []
                    var pinnedIds: [Int64] = []

                    let addedMessages = messages.compactMap { message -> StoreMessage? in
                        return StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: false)
                    }

                    var minIndex: StoredPeerThreadCombinedState.Index?

                    for dialog in dialogs {
                        switch dialog {
                        case let .savedDialog(savedDialogData):
                            let (flags, peer, topMessage) = (savedDialogData.flags, savedDialogData.peer, savedDialogData.topMessage)
                            if (flags & (1 << 2)) != 0 {
                                pinnedIds.append(peer.peerId.toInt64())
                            }

                            let data = MessageHistoryThreadData(
                                creationDate: 0,
                                isOwnedByMe: true,
                                author: peer.peerId,
                                info: EngineMessageHistoryThread.Info(
                                    title: "",
                                    icon: nil,
                                    iconColor: 0
                                ),
                                incomingUnreadCount: 0,
                                isMarkedUnread: false,
                                maxIncomingReadId: 0,
                                maxKnownMessageId: topMessage,
                                maxOutgoingReadId: 0,
                                isClosed: false,
                                isHidden: false,
                                notificationSettings: TelegramPeerNotificationSettings.defaultSettings,
                                isMessageFeeRemoved: false
                            )

                            var topTimestamp: Int32 = 1
                            for message in addedMessages {
                                if message.id.peerId == peerId && message.threadId == peer.peerId.toInt64() {
                                    topTimestamp = max(topTimestamp, message.timestamp)
                                }
                            }

                            let topicIndex = StoredPeerThreadCombinedState.Index(timestamp: topTimestamp, threadId: peer.peerId.toInt64(), messageId: topMessage)
                            if let minIndexValue = minIndex {
                                if topicIndex < minIndexValue {
                                    minIndex = topicIndex
                                }
                            } else {
                                minIndex = topicIndex
                            }

                            var threadPeer: Peer?
                            for user in users {
                                if user.peerId == peer.peerId {
                                    threadPeer = TelegramUser(user: user)
                                    break
                                }
                            }

                            items.append(LoadMessageHistoryThreadsResult.Item(
                                threadId: peer.peerId.toInt64(),
                                data: data,
                                topMessage: topMessage,
                                unreadMentionsCount: 0,
                                unreadReactionsCount: 0,
                                unreadPollVoteCount: 0,
                                index: topicIndex,
                                threadPeer: threadPeer
                            ))
                        case let .monoForumDialog(monoForumDialogData):
                            let (flags, peer, topMessage, readInboxMaxId, readOutboxMaxId, unreadCount, unreadReactionsCount) = (monoForumDialogData.flags, monoForumDialogData.peer, monoForumDialogData.topMessage, monoForumDialogData.readInboxMaxId, monoForumDialogData.readOutboxMaxId, monoForumDialogData.unreadCount, monoForumDialogData.unreadReactionsCount)
                            let isMarkedUnread = (flags & (1 << 3)) != 0
                            let data = MessageHistoryThreadData(
                                creationDate: 0,
                                isOwnedByMe: true,
                                author: accountPeerId,
                                info: EngineMessageHistoryThread.Info(
                                    title: "",
                                    icon: nil,
                                    iconColor: 0
                                ),
                                incomingUnreadCount: unreadCount,
                                isMarkedUnread: isMarkedUnread,
                                maxIncomingReadId: readInboxMaxId,
                                maxKnownMessageId: topMessage,
                                maxOutgoingReadId: readOutboxMaxId,
                                isClosed: false,
                                isHidden: false,
                                notificationSettings: TelegramPeerNotificationSettings.defaultSettings,
                                isMessageFeeRemoved: (flags & (1 << 4)) != 0
                            )

                            var topTimestamp: Int32 = 1
                            for message in addedMessages {
                                if message.id.peerId == peerId && message.threadId == peer.peerId.toInt64() {
                                    topTimestamp = max(topTimestamp, message.timestamp)
                                }
                            }

                            let topicIndex = StoredPeerThreadCombinedState.Index(timestamp: topTimestamp, threadId: peer.peerId.toInt64(), messageId: topMessage)
                            if let minIndexValue = minIndex {
                                if topicIndex < minIndexValue {
                                    minIndex = topicIndex
                                }
                            } else {
                                minIndex = topicIndex
                            }

                            var threadPeer: Peer?
                            for user in users {
                                if user.peerId == peer.peerId {
                                    threadPeer = TelegramUser(user: user)
                                    break
                                }
                            }

                            items.append(LoadMessageHistoryThreadsResult.Item(
                                threadId: peer.peerId.toInt64(),
                                data: data,
                                topMessage: topMessage,
                                unreadMentionsCount: 0,
                                unreadReactionsCount: unreadReactionsCount,
                                unreadPollVoteCount: 0,
                                index: topicIndex,
                                threadPeer: threadPeer
                            ))
                        }
                    }

                    var pinnedThreadIds: [Int64]?
                    if offsetIndex == nil {
                        pinnedThreadIds = pinnedIds
                    }

                    var nextIndex: StoredPeerThreadCombinedState.Index
                    if dialogs.count != 0 {
                        nextIndex = minIndex ?? StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
                    } else {
                        nextIndex = StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
                    }
                    if let offsetIndex = offsetIndex, nextIndex == offsetIndex {
                        nextIndex = StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
                    }

                    let combinedState = PeerThreadCombinedState(validIndexBoundary: nextIndex)

                    return .single(LoadMessageHistoryThreadsResult(
                        peerId: peerId,
                        items: items,
                        messages: addedMessages,
                        pinnedThreadIds: pinnedThreadIds,
                        combinedState: combinedState,
                        users: users,
                        chats: chats
                    ))
                case .savedDialogsNotModified:
                    // Nothing to write, and the boundary stays: a page with no items. It completed with no value, so a
                    // channel's topic reset combined with it never produced its result (M5c's L-2; unreachable while the
                    // request sends no hash).
                    return .single(LoadMessageHistoryThreadsResult(
                        peerId: peerId,
                        items: [],
                        messages: [],
                        pinnedThreadIds: nil,
                        combinedState: PeerThreadCombinedState(validIndexBoundary: offsetIndex),
                        users: [],
                        chats: []
                    ))
                }
            }
            return signal
        } else {
            let signal: Signal<LoadMessageHistoryThreadsResult, LoadMessageHistoryThreadsError> = postbox.transaction { transaction -> Api.InputPeer? in
                guard let peer = transaction.getPeer(peerId) else {
                    return nil
                }
                if let channel = peer as? TelegramChannel {
                    if !channel.flags.contains(.isForum) {
                        return nil
                    }
                    return apiInputPeer(channel)
                } else if let user = peer as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum) {
                    return apiInputPeer(user)
                } else {
                    return nil
                }
            }
            |> castError(LoadMessageHistoryThreadsError.self)
            |> mapToSignal { inputPeer -> Signal<LoadMessageHistoryThreadsResult, LoadMessageHistoryThreadsError> in
                guard let inputPeer else {
                    return .fail(.generic)
                }
                var flags: Int32 = 0
                
                if query != nil {
                    flags |= 1 << 0
                }
                
                var offsetDate: Int32 = 0
                var offsetId: Int32 = 0
                var offsetTopic: Int32 = 0
                if let offsetIndex = offsetIndex {
                    offsetDate = offsetIndex.timestamp
                    offsetId = offsetIndex.messageId
                    offsetTopic = Int32(clamping: offsetIndex.threadId)
                }
                let signal: Signal<LoadMessageHistoryThreadsResult, LoadMessageHistoryThreadsError> = network.request(Api.functions.messages.getForumTopics(
                    flags: flags,
                    peer: inputPeer,
                    q: query,
                    offsetDate: offsetDate,
                    offsetId: offsetId,
                    offsetTopic: offsetTopic,
                    limit: Int32(limit)
                ))
                |> mapError { _ -> LoadMessageHistoryThreadsError in
                    return .generic
                }
                |> mapToSignal { result -> Signal<LoadMessageHistoryThreadsResult, LoadMessageHistoryThreadsError> in
                    switch result {
                    case let .forumTopics(forumTopicsData):
                        let (topics, messages, chats, users, pts) = (forumTopicsData.topics, forumTopicsData.messages, forumTopicsData.chats, forumTopicsData.users, forumTopicsData.pts)
                        var items: [LoadMessageHistoryThreadsResult.Item] = []
                        var pinnedIds: [Int64] = []
                        
                        let addedMessages = messages.compactMap { message -> StoreMessage? in
                            return StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: true)
                        }
                        
                        var minIndex: StoredPeerThreadCombinedState.Index?
                        
                        for topic in topics {
                            switch topic {
                            case let .forumTopic(forumTopicData):
                                let (flags, id, date, peer, title, iconColor, iconEmojiId, topMessage, readInboxMaxId, readOutboxMaxId, unreadCount, unreadMentionsCount, unreadReactionsCount, unreadPollVoteCount, fromId, notifySettings, draft) = (forumTopicData.flags, forumTopicData.id, forumTopicData.date, forumTopicData.peer, forumTopicData.title, forumTopicData.iconColor, forumTopicData.iconEmojiId, forumTopicData.topMessage, forumTopicData.readInboxMaxId, forumTopicData.readOutboxMaxId, forumTopicData.unreadCount, forumTopicData.unreadMentionsCount, forumTopicData.unreadReactionsCount, forumTopicData.unreadPollVotesCount, forumTopicData.fromId, forumTopicData.notifySettings, forumTopicData.draft)
                                let _ = draft
                                let _ = peer
                                
                                if (flags & (1 << 3)) != 0 {
                                    pinnedIds.append(Int64(id))
                                }
                                
                                let data = MessageHistoryThreadData(
                                    creationDate: date,
                                    isOwnedByMe: (flags & (1 << 1)) != 0,
                                    author: fromId.peerId,
                                    info: EngineMessageHistoryThread.Info(
                                        title: title,
                                        icon: iconEmojiId == 0 ? nil : iconEmojiId,
                                        iconColor: iconColor
                                    ),
                                    incomingUnreadCount: unreadCount,
                                    isMarkedUnread: false,
                                    maxIncomingReadId: readInboxMaxId,
                                    maxKnownMessageId: topMessage,
                                    maxOutgoingReadId: readOutboxMaxId,
                                    isClosed: (flags & (1 << 2)) != 0,
                                    isHidden: (flags & (1 << 6)) != 0,
                                    notificationSettings: TelegramPeerNotificationSettings(apiSettings: notifySettings),
                                    isMessageFeeRemoved: false
                                )
                                
                                var topTimestamp = date
                                for message in addedMessages {
                                    if message.id.peerId == peerId && message.threadId == Int64(id) {
                                        topTimestamp = max(topTimestamp, message.timestamp)
                                    }
                                }
                                
                                let topicIndex = StoredPeerThreadCombinedState.Index(timestamp: topTimestamp, threadId: Int64(id), messageId: topMessage)
                                if let minIndexValue = minIndex {
                                    if topicIndex < minIndexValue {
                                        minIndex = topicIndex
                                    }
                                } else {
                                    minIndex = topicIndex
                                }
                                
                                items.append(LoadMessageHistoryThreadsResult.Item(
                                    threadId: Int64(id),
                                    data: data,
                                    topMessage: topMessage,
                                    unreadMentionsCount: unreadMentionsCount,
                                    unreadReactionsCount: unreadReactionsCount,
                                    unreadPollVoteCount: unreadPollVoteCount,
                                    index: topicIndex,
                                    threadPeer: nil
                                ))
                            case .forumTopicDeleted:
                                break
                            }
                        }
                        
                        var pinnedThreadIds: [Int64]?
                        if offsetIndex == nil {
                            pinnedThreadIds = pinnedIds
                        }
                        
                        var nextIndex: StoredPeerThreadCombinedState.Index
                        if topics.count != 0 {
                            nextIndex = minIndex ?? StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
                        } else {
                            nextIndex = StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
                        }
                        if let offsetIndex = offsetIndex, nextIndex == offsetIndex {
                            nextIndex = StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 0, messageId: 1)
                        }
                        
                        let combinedState = PeerThreadCombinedState(validIndexBoundary: nextIndex)
                        
                        return .single(LoadMessageHistoryThreadsResult(
                            peerId: peerId,
                            items: items,
                            messages: addedMessages,
                            pinnedThreadIds: pinnedThreadIds,
                            combinedState: combinedState,
                            users: users,
                            chats: chats,
                            pts: pts
                        ))
                    }
                }
                return signal
            }
            
            return signal
        }
    }
}

/// Topic-list pages written (the old path's pages, the channel's topic reset on both paths, the saved-messages rebuild):
/// each topic's record is the server's, keeping a local read ahead of it (`messageHistoryThreadDataKeepingLocalRead`).
func applyLoadMessageHistoryThreadsResults(accountPeerId: PeerId, transaction: Transaction, results: [LoadMessageHistoryThreadsResult]) {
    for result in results {
        let parsedPeers = AccumulatedPeers(transaction: transaction, chats: result.chats, users: result.users)
        updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
        
        let _ = InternalAccountState.addMessages(transaction: transaction, messages: result.messages, location: .Random)
        
        for item in result.items {
            let info: StoredMessageHistoryThreadInfo?
            if let data = item.data {
                info = StoredMessageHistoryThreadInfo(messageHistoryThreadDataKeepingLocalRead(stored: storedMessageHistoryThreadData(transaction: transaction, peerId: result.peerId, threadId: item.threadId), server: data))
            } else {
                info = telegramPostboxSeedConfiguration.automaticThreadIndexInfo(result.peerId, item.threadId)
            }
            guard let info else {
                continue
            }
            
            transaction.setMessageHistoryThreadInfo(peerId: result.peerId, threadId: item.threadId, info: info)
            
            transaction.replaceMessageTagSummary(peerId: result.peerId, threadId: item.threadId, tagMask: .unseenPersonalMessage, namespace: Namespaces.Message.Cloud, customTag: nil, count: item.unreadMentionsCount, maxId: item.topMessage)
            transaction.replaceMessageTagSummary(peerId: result.peerId, threadId: item.threadId, tagMask: .unseenReaction, namespace: Namespaces.Message.Cloud, customTag: nil, count: item.unreadReactionsCount, maxId: item.topMessage)
            transaction.replaceMessageTagSummary(peerId: result.peerId, threadId: item.threadId, tagMask: .unseenPollVote, namespace: Namespaces.Message.Cloud, customTag: nil, count: item.unreadPollVoteCount, maxId: item.topMessage)
            
            if item.topMessage != 0 {
                //transaction.removeHole(peerId: result.peerId, threadId: item.threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: item.topMessage ... (Int32.max - 1))
            }
            
            for message in result.messages {
                if message.id.peerId == result.peerId && message.threadId == item.threadId {
                    if case let .Id(messageId) = message.id {
                        for media in message.media {
                            if let action = media as? TelegramMediaAction {
                                if case .topicCreated = action.action {
                                    transaction.removeHole(peerId: messageId.peerId, threadId: item.threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... messageId.id)
                                }
                            }
                        }
                    }
                }
            }
        }
        
        if let pinnedThreadIds = result.pinnedThreadIds {
            if result.peerId == accountPeerId {
                // The saved chats' order: a local pin still queued is kept (decision 7, "keep local, re-base").
                setServerSavedChatsPinnedThreads(transaction: transaction, accountPeerId: accountPeerId, server: pinnedThreadIds)
            } else {
                transaction.setPeerPinnedThreads(peerId: result.peerId, threadIds: pinnedThreadIds)
            }
        }
        
        if let entry = StoredPeerThreadCombinedState(result.combinedState) {
            transaction.setPeerThreadCombinedState(peerId: result.peerId, state: entry)
        }
    }
}

public extension EngineMessageHistoryThread {
    struct NotificationException: Equatable {
        public var threadId: Int64
        public var info: EngineMessageHistoryThread.Info
        public var notificationSettings: EnginePeer.NotificationSettings
        
        public init(
            threadId: Int64,
            info: EngineMessageHistoryThread.Info,
            notificationSettings: EnginePeer.NotificationSettings
        ) {
            self.threadId = threadId
            self.info = info
            self.notificationSettings = notificationSettings
        }
    }
}

func _internal_forumChannelTopicNotificationExceptions(account: Account, id: EnginePeer.Id) -> Signal<[EngineMessageHistoryThread.NotificationException], NoError> {
    return account.postbox.transaction { transaction -> Peer? in
        return transaction.getPeer(id)
    }
    |> mapToSignal { peer -> Signal<[EngineMessageHistoryThread.NotificationException], NoError> in
        guard let inputPeer = peer.flatMap(apiInputPeer) else {
            return .single([])
        }
        
        return account.network.request(Api.functions.account.getNotifyExceptions(flags: 1 << 0, peer: Api.InputNotifyPeer.inputNotifyPeer(.init(peer: inputPeer))))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.Updates?, NoError> in
            return .single(nil)
        }
        |> map { result -> [(threadId: Int64, notificationSettings: EnginePeer.NotificationSettings)] in
            guard let result = result else {
                return []
            }
            
            var list: [(threadId: Int64, notificationSettings: EnginePeer.NotificationSettings)] = []
            for update in result.allUpdates {
                switch update {
                case let .updateNotifySettings(updateNotifySettingsData):
                    let (peer, notifySettings) = (updateNotifySettingsData.peer, updateNotifySettingsData.notifySettings)
                    switch peer {
                    case let .notifyForumTopic(notifyForumTopicData):
                        let topMsgId = notifyForumTopicData.topMsgId
                        list.append((Int64(topMsgId), EnginePeer.NotificationSettings(TelegramPeerNotificationSettings(apiSettings: notifySettings))))
                    default:
                        break
                    }
                default:
                    break
                }
            }
            return list
        }
        |> mapToSignal { list -> Signal<[EngineMessageHistoryThread.NotificationException], NoError> in
            return account.network.request(Api.functions.messages.getForumTopicsByID(peer: inputPeer, topics: list.map { Int32(clamping: $0.threadId) }))
            |> map { result -> [EngineMessageHistoryThread.NotificationException] in
                var infoMapping: [Int64: EngineMessageHistoryThread.Info] = [:]
                
                switch result {
                case let .forumTopics(forumTopicsData):
                    let topics = forumTopicsData.topics
                    for topic in topics {
                        switch topic {
                        case let .forumTopic(forumTopicData):
                            let (id, title, iconColor, iconEmojiId) = (forumTopicData.id, forumTopicData.title, forumTopicData.iconColor, forumTopicData.iconEmojiId)
                            infoMapping[Int64(id)] = EngineMessageHistoryThread.Info(title: title, icon: iconEmojiId, iconColor: iconColor)
                        case .forumTopicDeleted:
                            break
                        }
                    }
                }
                
                return list.compactMap { item -> EngineMessageHistoryThread.NotificationException? in
                    if let info = infoMapping[item.threadId] {
                        return EngineMessageHistoryThread.NotificationException(threadId: item.threadId, info: info, notificationSettings: item.notificationSettings)
                    } else {
                        return nil
                    }
                }
            }
            |> `catch` { _ -> Signal<[EngineMessageHistoryThread.NotificationException], NoError> in
                return .single([])
            }
        }
    }
}

public func _internal_searchForumTopics(account: Account, peerId: EnginePeer.Id, query: String) -> Signal<[EngineChatList.Item], NoError> {
    return _internal_requestMessageHistoryThreads(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peerId: peerId, query: query, offsetIndex: nil, limit: 100)
    |> map(Optional.init)
    |> `catch` { _ -> Signal<LoadMessageHistoryThreadsResult?, NoError> in
        return .single(nil)
    }
    |> mapToSignal { result -> Signal<[EngineChatList.Item], NoError> in
        guard let result else {
            return .single([])
        }
        return account.postbox.transaction { transcation -> [EngineChatList.Item] in
            guard let peer = transcation.getPeer(peerId) else {
                return []
            }
            
            var items: [EngineChatList.Item] = []
            for item in result.items {
                guard let index = item.index else {
                    continue
                }
                guard let itemData = item.data else {
                    continue
                }
                items.append(EngineChatList.Item(
                    id: .forum(item.threadId),
                    index: .forum(pinnedIndex: .none, timestamp: index.timestamp, threadId: index.threadId, namespace: Namespaces.Message.Cloud, id: index.messageId),
                    messages: [],
                    readCounters: nil,
                    isMuted: false,
                    draft: nil,
                    threadData: item.data,
                    renderedPeer: EngineRenderedPeer(peer: EnginePeer(peer)),
                    presence: nil,
                    hasUnseenMentions: false,
                    hasUnseenReactions: false,
                    hasUnseenPollVotes: false,
                    forumTopicData: EngineChatList.ForumTopicData(
                        id: item.threadId,
                        title: itemData.info.title,
                        iconFileId: itemData.info.icon,
                        iconColor: itemData.info.iconColor,
                        maxOutgoingReadMessageId: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: itemData.maxOutgoingReadId),
                        isUnread: false,
                        threadPeer: item.threadPeer.flatMap(EnginePeer.init)
                    ),
                    topForumTopicItems: [],
                    hasFailed: false,
                    isContact: false,
                    autoremoveTimeout: nil,
                    storyStats: nil,
                    displayAsTopicList: false,
                    isPremiumRequiredToMessage: false,
                    mediaDraftContentType: nil
                ))
            }
            
            return items
        }
    }
}

public final class ForumChannelTopics {
    private final class Impl {
        private let queue: Queue
        
        private let account: Account
        private let peerId: PeerId
        
        private let statePromise = Promise<State>()
        var state: Signal<State, NoError> {
            return self.statePromise.get()
        }
        
        private let loadMoreDisposable = MetaDisposable()
        private let updateDisposable = MetaDisposable()
        
        init(queue: Queue, account: Account, peerId: PeerId) {
            self.queue = queue
            self.account = account
            self.peerId = peerId
            
            self.updateDisposable.set(account.viewTracker.polledChannel(peerId: peerId).start())
        }
        
        deinit {
            assert(self.queue.isCurrent())
            
            self.loadMoreDisposable.dispose()
            self.updateDisposable.dispose()
        }
    }
    
    public struct Item: Equatable {
        public var id: Int64
        public var info: EngineMessageHistoryThread.Info
        public var index: MessageIndex
        public var topMessage: EngineMessage?
        
        init(
            id: Int64,
            info: EngineMessageHistoryThread.Info,
            index: MessageIndex,
            topMessage: EngineMessage?
        ) {
            self.id = id
            self.info = info
            self.index = index
            self.topMessage = topMessage
        }
    }
    
    public struct State: Equatable {
        public var items: [Item]
        
        init(items: [Item]) {
            self.items = items
        }
    }
    
    private let queue: Queue
    private let impl: QueueLocalObject<Impl>
    
    public var state: Signal<State, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.state.start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }
    
    public init(account: Account, peerId: PeerId) {
        let queue = Queue()
        self.queue = queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return Impl(queue: queue, account: account, peerId: peerId)
        })
    }
}
