import Postbox

public final class EngineChatList: Equatable {
    public enum Group {
        case root
        case archive
    }

    public typealias StoryStats = PeerStoryStats

    public enum PinnedItem {
        public typealias Id = PinnedItemId
    }

    public enum RelativePosition {
        case later(than: EngineChatList.Item.Index?)
        case earlier(than: EngineChatList.Item.Index?)
    }
    
    public struct Draft: Equatable {
        public var text: String
        public var entities: [MessageTextEntity]
        
        public init(text: String, entities: [MessageTextEntity]) {
            self.text = text
            self.entities = entities
        }
    }
    
    public final class ForumTopicData: Equatable {
        public let id: Int64
        public let title: String
        public let iconFileId: Int64?
        public let iconColor: Int32
        public let maxOutgoingReadMessageId: EngineMessage.Id
        public let isUnread: Bool
        public let threadPeer: EnginePeer?
        
        public init(id: Int64, title: String, iconFileId: Int64?, iconColor: Int32, maxOutgoingReadMessageId: EngineMessage.Id, isUnread: Bool, threadPeer: EnginePeer?) {
            self.id = id
            self.title = title
            self.iconFileId = iconFileId
            self.iconColor = iconColor
            self.maxOutgoingReadMessageId = maxOutgoingReadMessageId
            self.isUnread = isUnread
            self.threadPeer = threadPeer
        }
        
        public static func ==(lhs: ForumTopicData, rhs: ForumTopicData) -> Bool {
            if lhs.id != rhs.id {
                return false
            }
            if lhs.title != rhs.title {
                return false
            }
            if lhs.iconFileId != rhs.iconFileId {
                return false
            }
            if lhs.iconColor != rhs.iconColor {
                return false
            }
            if lhs.maxOutgoingReadMessageId != rhs.maxOutgoingReadMessageId {
                return false
            }
            if lhs.isUnread != rhs.isUnread {
                return false
            }
            if lhs.threadPeer != rhs.threadPeer {
                return false
            }
            return true
        }
    }
    
    public enum MediaDraftContentType: Int32 {
        case audio
        case video
    }

    public final class Item: Equatable {
        public enum Id: Hashable {
            case chatList(EnginePeer.Id)
            case forum(Int64)
        }
        
        public enum PinnedIndex: Equatable, Comparable {
            case none
            case index(Int)
            
            public static func <(lhs: PinnedIndex, rhs: PinnedIndex) -> Bool {
                switch lhs {
                case .none:
                    switch rhs {
                    case .none:
                        return false
                    case .index:
                        return false
                    }
                case let .index(lhsValue):
                    switch rhs {
                    case .none:
                        return true
                    case let .index(rhsValue):
                        return lhsValue >= rhsValue
                    }
                }
            }
        }
        
        public enum Index: Equatable, Comparable {
            public typealias ChatList = ChatListIndex
            
            case chatList(ChatListIndex)
            case forum(pinnedIndex: PinnedIndex, timestamp: Int32, threadId: Int64, namespace: EngineMessage.Id.Namespace, id: EngineMessage.Id.Id)
            
            public static func <(lhs: Index, rhs: Index) -> Bool {
                switch lhs {
                case let .chatList(lhsIndex):
                    if case let .chatList(rhsIndex) = rhs {
                        return lhsIndex < rhsIndex
                    } else {
                        return true
                    }
                case let .forum(lhsPinnedIndex, lhsTimestamp, lhsThreadId, lhsNamespace, lhsId):
                    if case let .forum(rhsPinnedIndex, rhsTimestamp, rhsThreadId, rhsNamespace, rhsId) = rhs {
                        if lhsPinnedIndex != rhsPinnedIndex {
                            return lhsPinnedIndex < rhsPinnedIndex
                        }
                        if lhsTimestamp != rhsTimestamp {
                            return lhsTimestamp < rhsTimestamp
                        }
                        if lhsThreadId != rhsThreadId {
                            return lhsThreadId < rhsThreadId
                        }
                        if lhsNamespace != rhsNamespace {
                            return lhsNamespace < rhsNamespace
                        }
                        return lhsId < rhsId
                    } else {
                        return false
                    }
                }
            }
        }

        public let id: Id
        public let index: Index
        public let messages: [EngineMessage]
        public let readCounters: EnginePeerReadCounters?
        public let isMuted: Bool
        public let draft: Draft?
        public let threadData: MessageHistoryThreadData?
        public let renderedPeer: EngineRenderedPeer
        public let presence: EnginePeer.Presence?
        public let hasUnseenMentions: Bool
        public let hasUnseenReactions: Bool
        public let hasUnseenPollVotes: Bool
        public let forumTopicData: ForumTopicData?
        public let topForumTopicItems: [EngineChatList.ForumTopicData]
        public let hasFailed: Bool
        public let isContact: Bool
        public let autoremoveTimeout: Int32?
        public let storyStats: StoryStats?
        public let displayAsTopicList: Bool
        public let isPremiumRequiredToMessage: Bool
        public let mediaDraftContentType: EngineChatList.MediaDraftContentType?
        /// The server marked the chat as spam: the row shows the SPAM badge.
        public let isSpam: Bool

        public init(
            id: Id,
            index: Index,
            messages: [EngineMessage],
            readCounters: EnginePeerReadCounters?,
            isMuted: Bool,
            draft: Draft?,
            threadData: MessageHistoryThreadData?,
            renderedPeer: EngineRenderedPeer,
            presence: EnginePeer.Presence?,
            hasUnseenMentions: Bool,
            hasUnseenReactions: Bool,
            hasUnseenPollVotes: Bool,
            forumTopicData: ForumTopicData?,
            topForumTopicItems: [EngineChatList.ForumTopicData],
            hasFailed: Bool,
            isContact: Bool,
            autoremoveTimeout: Int32?,
            storyStats: StoryStats?,
            displayAsTopicList: Bool,
            isPremiumRequiredToMessage: Bool,
            mediaDraftContentType: EngineChatList.MediaDraftContentType?,
            isSpam: Bool = false
        ) {
            self.id = id
            self.index = index
            self.messages = messages
            self.readCounters = readCounters
            self.isMuted = isMuted
            self.draft = draft
            self.threadData = threadData
            self.renderedPeer = renderedPeer
            self.presence = presence
            self.hasUnseenMentions = hasUnseenMentions
            self.hasUnseenReactions = hasUnseenReactions
            self.hasUnseenPollVotes = hasUnseenPollVotes
            self.forumTopicData = forumTopicData
            self.topForumTopicItems = topForumTopicItems
            self.hasFailed = hasFailed
            self.isContact = isContact
            self.autoremoveTimeout = autoremoveTimeout
            self.storyStats = storyStats
            self.displayAsTopicList = displayAsTopicList
            self.isPremiumRequiredToMessage = isPremiumRequiredToMessage
            self.mediaDraftContentType = mediaDraftContentType
            self.isSpam = isSpam
        }
        
        public static func ==(lhs: Item, rhs: Item) -> Bool {
            if lhs.id != rhs.id {
                return false
            }
            if lhs.index != rhs.index {
                return false
            }
            if lhs.messages != rhs.messages {
                return false
            }
            if lhs.readCounters != rhs.readCounters {
                return false
            }
            if lhs.isMuted != rhs.isMuted {
                return false
            }
            if lhs.draft != rhs.draft {
                return false
            }
            if lhs.threadData != rhs.threadData {
                return false
            }
            if lhs.renderedPeer != rhs.renderedPeer {
                return false
            }
            if lhs.presence != rhs.presence {
                return false
            }
            if lhs.hasUnseenMentions != rhs.hasUnseenMentions {
                return false
            }
            if lhs.hasUnseenReactions != rhs.hasUnseenReactions {
                return false
            }
            if lhs.hasUnseenPollVotes != rhs.hasUnseenPollVotes {
                return false
            }
            if lhs.forumTopicData != rhs.forumTopicData {
                return false
            }
            if lhs.topForumTopicItems != rhs.topForumTopicItems {
                return false
            }
            if lhs.hasFailed != rhs.hasFailed {
                return false
            }
            if lhs.isContact != rhs.isContact {
                return false
            }
            if lhs.autoremoveTimeout != rhs.autoremoveTimeout {
                return false
            }
            if lhs.storyStats != rhs.storyStats {
                return false
            }
            if lhs.displayAsTopicList != rhs.displayAsTopicList {
                return false
            }
            if lhs.isPremiumRequiredToMessage != rhs.isPremiumRequiredToMessage {
                return false
            }
            if lhs.isSpam != rhs.isSpam {
                return false
            }
            if lhs.mediaDraftContentType != rhs.mediaDraftContentType {
                return false
            }
            return true
        }
    }

    public final class GroupItem: Equatable {
        public final class Item: Equatable {
            public let peer: EngineRenderedPeer
            public let isUnread: Bool

            public init(peer: EngineRenderedPeer, isUnread: Bool) {
                self.peer = peer
                self.isUnread = isUnread
            }

            public static func ==(lhs: Item, rhs: Item) -> Bool {
                if lhs.peer != rhs.peer {
                    return false
                }
                if lhs.isUnread != rhs.isUnread {
                    return false
                }
                return true
            }
        }

        public let id: Group
        public let topMessage: EngineMessage?
        public let items: [Item]
        public let unreadCount: Int

        public init(
            id: Group,
            topMessage: EngineMessage?,
            items: [Item],
            unreadCount: Int
        ) {
            self.id = id
            self.topMessage = topMessage
            self.items = items
            self.unreadCount = unreadCount
        }

        public static func ==(lhs: GroupItem, rhs: GroupItem) -> Bool {
            if lhs.id != rhs.id {
                return false
            }
            if lhs.topMessage?.index != rhs.topMessage?.index {
                return false
            }
            if lhs.topMessage?.stableVersion != rhs.topMessage?.stableVersion {
                return false
            }
            if lhs.items != rhs.items {
                return false
            }
            if lhs.unreadCount != rhs.unreadCount {
                return false
            }
            return true
        }
    }

    public final class AdditionalItem: Equatable {
        public final class PromoInfo: Equatable {
            public enum Content: Equatable {
                case proxy
                case psa(type: String, message: String?)
            }

            public let content: Content

            public init(content: Content) {
                self.content = content
            }
            
            public static func ==(lhs: PromoInfo, rhs: PromoInfo) -> Bool {
                if lhs.content != rhs.content {
                    return false
                }
                
                return true
            }
        }

        public let item: Item
        public let promoInfo: PromoInfo

        public init(item: Item, promoInfo: PromoInfo) {
            self.item = item
            self.promoInfo = promoInfo
        }
        
        public static func ==(lhs: AdditionalItem, rhs: AdditionalItem) -> Bool {
            if lhs.item != rhs.item {
                return false
            }
            if lhs.promoInfo != rhs.promoInfo {
                return false
            }
            
            return true
        }
    }

    public let items: [Item]
    public let groupItems: [GroupItem]
    public let additionalItems: [AdditionalItem]
    public let hasEarlier: Bool
    public let hasLater: Bool
    public let isLoading: Bool
    public let holeIndex: EngineMessage.Index?

    public init(
        items: [Item],
        groupItems: [GroupItem],
        additionalItems: [AdditionalItem],
        hasEarlier: Bool,
        hasLater: Bool,
        isLoading: Bool,
        holeIndex: EngineMessage.Index? = nil
    ) {
        self.items = items
        self.groupItems = groupItems
        self.additionalItems = additionalItems
        self.hasEarlier = hasEarlier
        self.hasLater = hasLater
        self.isLoading = isLoading
        self.holeIndex = holeIndex
    }
    
    public static func ==(lhs: EngineChatList, rhs: EngineChatList) -> Bool {
        if lhs.items != rhs.items {
            return false
        }
        if lhs.groupItems != rhs.groupItems {
            return false
        }
        if lhs.additionalItems != rhs.additionalItems {
            return false
        }
        if lhs.hasEarlier != rhs.hasEarlier {
            return false
        }
        if lhs.hasLater != rhs.hasLater {
            return false
        }
        if lhs.isLoading != rhs.isLoading {
            return false
        }
        if lhs.holeIndex != rhs.holeIndex {
            return false
        }
        
        return true
    }
}

public extension EngineChatList.Item {
    func withUpdatedCommunitySummary(messages: [EngineMessage], readCounters: EnginePeerReadCounters?) -> EngineChatList.Item {
        let updatedReadCounters = readCounters.map { readCounters -> EnginePeerReadCounters in
            return EnginePeerReadCounters(state: readCounters._asReadCounters(), isMuted: self.isMuted)
        }

        return EngineChatList.Item(
            id: self.id,
            index: self.index,
            messages: messages,
            readCounters: updatedReadCounters,
            isMuted: self.isMuted,
            draft: self.draft,
            threadData: self.threadData,
            renderedPeer: self.renderedPeer,
            presence: self.presence,
            hasUnseenMentions: self.hasUnseenMentions,
            hasUnseenReactions: self.hasUnseenReactions,
            hasUnseenPollVotes: self.hasUnseenPollVotes,
            forumTopicData: self.forumTopicData,
            topForumTopicItems: self.topForumTopicItems,
            hasFailed: self.hasFailed,
            isContact: self.isContact,
            autoremoveTimeout: self.autoremoveTimeout,
            storyStats: self.storyStats,
            displayAsTopicList: self.displayAsTopicList,
            isPremiumRequiredToMessage: self.isPremiumRequiredToMessage,
            mediaDraftContentType: self.mediaDraftContentType,
            isSpam: self.isSpam
        )
    }
}

public extension EngineChatList.Group {
    init(_ group: PeerGroupId) {
        switch group {
        case .root:
            self = .root
        case let .group(value):
            assert(value == Namespaces.PeerGroup.archive.rawValue)
            self = .archive
        }
    }

    func _asGroup() -> PeerGroupId {
        switch self {
        case .root:
            return .root
        case .archive:
            return Namespaces.PeerGroup.archive
        }
    }
}

public extension EngineChatList.RelativePosition {
    init(_ position: ChatListRelativePosition) {
        switch position {
        case let .earlier(than):
            self = .earlier(than: than.flatMap(EngineChatList.Item.Index.chatList))
        case let .later(than):
            self = .later(than: than.flatMap(EngineChatList.Item.Index.chatList))
        }
    }

    func _asPosition() -> ChatListRelativePosition? {
        switch self {
        case let .earlier(than):
            guard case let .chatList(than) = than else {
                return nil
            }
            return .earlier(than: than)
        case let .later(than):
            guard case let .chatList(than) = than else {
                return nil
            }
            return .later(than: than)
        }
    }
}

private func calculateIsPremiumRequiredToMessage(accountPeerId: PeerId?, isPremium: Bool, targetPeer: Peer, cachedIsPremiumRequired: Bool) -> Bool {
    if isPremium {
        return false
    }
    if let accountPeerId, targetPeer.id == accountPeerId {
        return false
    }
    guard let targetPeer = targetPeer as? TelegramUser else {
        return false
    }
    if !targetPeer.flags.contains(.requirePremium) {
        return false
    }
    return cachedIsPremiumRequired
}

/// What the chat list's rows carry for their badges: the chat's counter keys (`EngineChatList.Item.hasUnseenMentions`,
/// `hasUnseenReactions`, `hasUnseenPollVotes`).
let chatListMessageCounterSummaryComponents = ChatListEntrySummaryComponents(counterKinds: [.mention, .reaction, .pollVote])

extension EngineChatList.Item {
    convenience init?(_ entry: ChatListEntry, accountPeerId: PeerId?, isPremium: Bool, displayAsTopicList: Bool) {
        switch entry {
        case let .MessageEntry(entryData):
            let index = entryData.index
            let messages = entryData.messages
            let readState = entryData.readState
            let isRemovedFromTotalUnreadCount = entryData.isRemovedFromTotalUnreadCount
            let embeddedState = entryData.embeddedInterfaceState
            let renderedPeer = entryData.renderedPeer
            let presence = entryData.presence
            let messageCounters = entryData.messageCounters
            let forumTopicData = entryData.forumTopicData
            let topForumTopics = entryData.topForumTopics
            let hasFailed = entryData.hasFailed
            let isContact = entryData.isContact
            let autoremoveTimeout = entryData.autoremoveTimeout
            
            let isSpam = (entryData.extractedCachedData?.base as? ExtractedChatListItemCachedData)?.isSpam ?? false
            var isPremiumRequiredToMessage = false
            if let targetPeer = renderedPeer.chatMainPeer, let extractedData = entryData.extractedCachedData?.base as? ExtractedChatListItemCachedData {
                isPremiumRequiredToMessage = calculateIsPremiumRequiredToMessage(accountPeerId: accountPeerId, isPremium: isPremium, targetPeer: targetPeer, cachedIsPremiumRequired: extractedData.isPremiumRequiredToMessage)
            }
            
            var draft: EngineChatList.Draft?
            var mediaDraftContentType: EngineChatList.MediaDraftContentType?
            if let embeddedState = embeddedState, let _ = embeddedState.overrideChatTimestamp {
                if let opaqueState = _internal_decodeStoredChatInterfaceState(state: embeddedState) {
                    if let text = opaqueState.synchronizeableInputState?.text {
                        draft = EngineChatList.Draft(text: text, entities: opaqueState.synchronizeableInputState?.entities ?? [])
                    }
                    mediaDraftContentType = opaqueState.mediaDraftState?.contentType
                }
            }
            
            // The counter index's keys: a local read has already taken its message out, so nothing pending is
            // subtracted.
            let hasUnseenMentions = (messageCounters[.mention]?.count ?? 0) > 0
            let hasUnseenReactions = (messageCounters[.reaction]?.count ?? 0) > 0
            let hasUnseenPollVotes = (messageCounters[.pollVote]?.count ?? 0) > 0
            
            var forumTopicDataValue: EngineChatList.ForumTopicData?
            if let forumTopicData {
                let id = forumTopicData.id
                if let forumTopicInfo = forumTopicData.info.data.get(MessageHistoryThreadData.self) {
                    forumTopicDataValue = EngineChatList.ForumTopicData(id: id, title: forumTopicInfo.info.title, iconFileId: forumTopicInfo.info.icon, iconColor: forumTopicInfo.info.iconColor, maxOutgoingReadMessageId: MessageId(peerId: index.messageIndex.id.peerId, namespace: Namespaces.Message.Cloud, id: forumTopicInfo.maxOutgoingReadId), isUnread: forumTopicInfo.incomingUnreadCount > 0, threadPeer: forumTopicData.threadPeer.flatMap(EnginePeer.init))
                }
            }
            
            var topForumTopicItems: [EngineChatList.ForumTopicData] = []
            for item in topForumTopics {
                if let forumTopicInfo = item.info.data.get(MessageHistoryThreadData.self) {
                    topForumTopicItems.append(EngineChatList.ForumTopicData(id: item.id, title: forumTopicInfo.info.title, iconFileId: forumTopicInfo.info.icon, iconColor: forumTopicInfo.info.iconColor, maxOutgoingReadMessageId: MessageId(peerId: index.messageIndex.id.peerId, namespace: Namespaces.Message.Cloud, id: forumTopicInfo.maxOutgoingReadId), isUnread: forumTopicInfo.incomingUnreadCount > 0, threadPeer: item.threadPeer.flatMap(EnginePeer.init)))
                }
            }
            
            let readCounters = readState.flatMap(EnginePeerReadCounters.init)
            
            if let channel = renderedPeer.peer as? TelegramChannel {
                if channel.isForumOrMonoForum {
                    draft = nil
                } else {
                    forumTopicDataValue = nil
                    topForumTopicItems = []
                }
            }

            self.init(
                id: .chatList(index.messageIndex.id.peerId),
                index: .chatList(index),
                messages: messages.map(EngineMessage.init),
                readCounters: readCounters,
                isMuted: isRemovedFromTotalUnreadCount,
                draft: draft,
                threadData: nil,
                renderedPeer: EngineRenderedPeer(renderedPeer),
                presence: presence.flatMap(EnginePeer.Presence.init),
                hasUnseenMentions: hasUnseenMentions,
                hasUnseenReactions: hasUnseenReactions,
                hasUnseenPollVotes: hasUnseenPollVotes,
                forumTopicData: forumTopicDataValue,
                topForumTopicItems: topForumTopicItems,
                hasFailed: hasFailed,
                isContact: isContact,
                autoremoveTimeout: autoremoveTimeout,
                storyStats: entryData.storyStats,
                displayAsTopicList: displayAsTopicList,
                isPremiumRequiredToMessage: isPremiumRequiredToMessage,
                mediaDraftContentType: mediaDraftContentType,
                isSpam: isSpam
            )
        case .HoleEntry:
            return nil
        }
    }
}

extension EngineChatList.GroupItem {
    convenience init(_ entry: ChatListGroupReferenceEntry) {
        self.init(
            id: EngineChatList.Group(entry.groupId),
            topMessage: entry.message.flatMap(EngineMessage.init),
            items: entry.renderedPeers.map { peer in
                return EngineChatList.GroupItem.Item(
                    peer: EngineRenderedPeer(peer.peer),
                    isUnread: peer.isUnread
                )
            },
            unreadCount: Int(entry.unreadState.count(countingCategory: .chats, mutedCategory: .all))
        )
    }
}

extension EngineChatList.AdditionalItem.PromoInfo {
    convenience init(_ item: PromoChatListItem) {
        let content: EngineChatList.AdditionalItem.PromoInfo.Content
        switch item.kind {
        case .proxy:
            content = .proxy
        case let .psa(type, message):
            content = .psa(type: type, message: message)
        }

        self.init(content: content)
    }
}

extension EngineChatList.AdditionalItem {
    convenience init?(_ entry: ChatListAdditionalItemEntry) {
        guard let item = EngineChatList.Item(entry.entry, accountPeerId: nil, isPremium: false, displayAsTopicList: false) else {
            return nil
        }
        guard let promoInfo = (entry.info as? PromoChatListItem).flatMap(EngineChatList.AdditionalItem.PromoInfo.init) else {
            return nil
        }
        self.init(item: item, promoInfo: promoInfo)
    }
}

public extension EngineChatList {
    convenience init(_ view: ChatListView, accountPeerId: PeerId, keepsChatsAtHoles: Bool = false) {
        var isLoading = false
        var holeIndex: EngineMessage.Index?
        
        var displaySavedMessagesAsTopicList = false
        if let value = view.displaySavedMessagesAsTopicList?.get(EngineDisplaySavedChatsAsTopics.self) {
            displaySavedMessagesAsTopicList = value.value
        }
        
        let isPremium = view.accountPeer?.isPremium ?? false

        var items: [EngineChatList.Item] = []
        if keepsChatsAtHoles {
            // A support account's list shows every chat it has and marks the hole instead of stopping at it.
            for entry in view.entries {
                switch entry {
                case .MessageEntry:
                    if let item = EngineChatList.Item(entry, accountPeerId: accountPeerId, isPremium: isPremium, displayAsTopicList: entry.index.messageIndex.id.peerId == accountPeerId ? displaySavedMessagesAsTopicList : false) {
                        items.append(item)
                    }
                case let .HoleEntry(hole):
                    holeIndex = hole.index
                }
            }
        } else if view.laterIndex == nil {
            // A window at the top of the list (the owner, 2026-11-10: "show the chats above"). Its chats above its
            // highest hole are the list's top, known without a gap: they show, and the window is loading only when it
            // has none (a hole at the very top: a fresh store, the archive after a reset). A top page shorter than the
            // screen's window (a first launch's 46 chats for `limit: 50`) puts the hole below it inside the window,
            // which showed nothing until the next page filled it. Postbox samples a top window down to its first hole,
            // so its entries are that hole and the chats above it.
            var aboveHighestHole: [EngineChatList.Item] = []
            var hasHole = false
            loop: for entry in view.entries.reversed() {
                switch entry {
                case .MessageEntry:
                    if let item = EngineChatList.Item(entry, accountPeerId: accountPeerId, isPremium: isPremium, displayAsTopicList: entry.index.messageIndex.id.peerId == accountPeerId ? displaySavedMessagesAsTopicList : false) {
                        aboveHighestHole.append(item)
                    }
                case .HoleEntry:
                    hasHole = true
                    break loop
                }
            }
            items = aboveHighestHole.reversed()
            isLoading = hasHole && items.isEmpty
        } else {
            loop: for entry in view.entries {
                switch entry {
                case .MessageEntry:
                    if let item = EngineChatList.Item(entry, accountPeerId: accountPeerId, isPremium: isPremium, displayAsTopicList: entry.index.messageIndex.id.peerId == accountPeerId ? displaySavedMessagesAsTopicList : false) {
                        items.append(item)
                    }
                case .HoleEntry:
                    isLoading = true
                    break loop
                }
            }
        }
        
        if holeIndex != nil && items.isEmpty {
            isLoading = true
        }

        self.init(
            items: items,
            groupItems: view.groupEntries.map(EngineChatList.GroupItem.init),
            additionalItems: view.additionalItemEntries.compactMap(EngineChatList.AdditionalItem.init),
            hasEarlier: view.earlierIndex != nil,
            hasLater: view.laterIndex != nil,
            isLoading: isLoading,
            holeIndex: holeIndex
        )
    }
}
