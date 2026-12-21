import Foundation

public struct GlobalMessageIdsNamespace: Hashable {
    public let peerIdNamespace: PeerId.Namespace
    public let messageIdNamespace: MessageId.Namespace
    
    public init(peerIdNamespace: PeerId.Namespace, messageIdNamespace: MessageId.Namespace) {
        self.peerIdNamespace = peerIdNamespace
        self.messageIdNamespace = messageIdNamespace
    }
}

/// A folder filter's counter test (`ChatListFilterPredicate.messageCounterKind`): whether the chat's key of `kind`
/// counts any message; nil without a kind. A local read has already taken its message out of the key, so nothing
/// pending is subtracted (the tag summary's calculation subtracted the pending reads).
func resolveChatListMessageCounterResult(postbox: PostboxImpl, peerId: PeerId, kind: MessageCounterKind?) -> Bool? {
    guard let kind else {
        return nil
    }
    return (postbox.messageCountersIndex.stats(MessageCounterKey(peerId: peerId, threadId: nil, kind: kind))?.count ?? 0) > 0
}

/// The counter stats of a chat's (or, with `threadId`, a thread's) keys of `kinds`, as views carry them: only kinds the
/// key has stats for.
func messageCounterStats(postbox: PostboxImpl, peerId: PeerId, threadId: Int64?, kinds: MessageCounterKind) -> [MessageCounterKind: MessageCounterStats] {
    var result: [MessageCounterKind: MessageCounterStats] = [:]
    for kind in MessageCounterKind.all where kinds.contains(kind) {
        if let stats = postbox.messageCountersIndex.stats(MessageCounterKey(peerId: peerId, threadId: threadId, kind: kind)) {
            result[kind] = stats
        }
    }
    return result
}

public final class SeedConfiguration {
    public let globalMessageIdsPeerIdNamespaces: Set<GlobalMessageIdsNamespace>
    public let initializeChatListWithHole: (topLevel: ChatListHole?, groups: ChatListHole?)
    public let messageHoles: [PeerId.Namespace: [MessageId.Namespace: Set<MessageTags>]]
    public let upgradedMessageHoles: [PeerId.Namespace: [MessageId.Namespace: Set<MessageTags>]]
    public let messageThreadHoles: (PeerId.Namespace, Int64?) -> [MessageId.Namespace]?
    public let messageTagsWithSummary: MessageTags
    public let existingGlobalMessageTags: GlobalMessageTags
    public let peerNamespacesRequiringMessageTextIndex: [PeerId.Namespace]
    public let peerSummaryCounterTags: (Peer, Bool) -> PeerSummaryCounterTags
    public let peerSummaryIsThreadBased: (Peer, Peer?) -> (value: Bool, threadsArePeers: Bool)
    public let additionalChatListIndexNamespace: MessageId.Namespace?
    public let messageNamespacesRequiringGroupStatsValidation: Set<MessageId.Namespace>
    public let defaultMessageNamespaceReadStates: [MessageId.Namespace: PeerReadState]
    public let chatMessagesNamespaces: Set<MessageId.Namespace>
    public let getGlobalNotificationSettings: (Transaction) -> PostboxGlobalNotificationSettings?
    public let defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings
    /// An update of a stored message: the stored attributes and text, the update's attributes to merge into, and its text
    /// (what the update keeps of the stored attributes may depend on whether the text changed).
    public let mergeMessageAttributes: (_ previous: [MessageAttribute], _ previousText: String, _ updated: inout [MessageAttribute], _ updatedText: String) -> Void
    public let decodeMessageThreadInfo: (CodableEntry) -> Message.AssociatedThreadInfo?
    public let decodeAutoremoveTimeout: (CachedPeerData) -> Int32?
    public let decodeDisplayPeerAsRegularChat: (CachedPeerData) -> Bool
    public let isPeerUpgradeMessage: (Message) -> Bool
    public let automaticThreadIndexInfo: (PeerId, Int64) -> StoredMessageHistoryThreadInfo?
    public let customTagsFromAttributes: ([MessageAttribute]) -> [MemoryBuffer]
    public let displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey
    /// The message namespace the unread counters' ids are in (`MessageCountersIndex`).
    public let messageCounterNamespace: MessageId.Namespace
    /// The counter kinds a message is a member of (unseen mention, reaction, poll vote), from its attributes and media;
    /// the message table keeps the counter index with it.
    public let messageCounterKinds: (MessageId, [MessageAttribute], [Media]) -> MessageCounterKind
    /// The message tags that counted each kind before the counter index (by their raw bits; the one-time conversion's
    /// input, `convertLegacyMessageCountersIfNeeded`).
    public let legacyMessageCounterTags: [MessageCounterKind: MessageTags]
    /// The counter kinds kept for a chat (`threadId` nil) or one of its threads, from its peer (nil when not stored):
    /// the one-time conversion makes keys only of these.
    public let messageCounterKeptKinds: (PeerId, Peer?, Int64?) -> MessageCounterKind
    /// The pending message actions that stand for a read here the server has not acknowledged, with the counter kinds each
    /// covers: while one is pending, a stored copy counted as a member of a covered kind (a server copy from before it had
    /// the read) is kept out of it, and the message's keys of that kind are unconfirmed and their version moved.
    public let messageCounterPendingReads: [PendingMessageActionType: MessageCounterKind]
    /// A message's version as a read here of `kinds` leaves it (the attributes and media with those kinds seen): what is
    /// stored of a copy whose kinds a pending read keeps out, so the UI shows it read and a later rewrite of it counts
    /// nothing again.
    public let messageCounterKeptOutVersion: (MessageCounterKind, [MessageAttribute], [Media]) -> ([MessageAttribute], [Media])
    /// The chats that keep a history anchor (`MessageHistoryAnchor`, the no-hidden-gap design), by peer namespace, and
    /// the message namespaces each keeps one in.
    public let messageHistoryAnchoredNamespaces: [PeerId.Namespace: Set<MessageId.Namespace>]
    /// An anchored chat's anchor the first time it is read with none stored (a database from before anchors): stored, the
    /// hook is not asked again for that chat.
    public let initialMessageHistoryAnchor: (Transaction, PeerId, MessageId.Namespace) -> MessageHistoryAnchor
    /// An anchored chat's stored anchor as it is read, given the stored one: what it returns is stored and read instead (a
    /// channel's anchor an older build moved elsewhere, after a downgrade and an upgrade again).
    public let storedMessageHistoryAnchor: (Transaction, PeerId, MessageId.Namespace, MessageHistoryAnchor) -> MessageHistoryAnchor

    public init(
        globalMessageIdsPeerIdNamespaces: Set<GlobalMessageIdsNamespace>,
        initializeChatListWithHole: (
            topLevel: ChatListHole?,
            groups: ChatListHole?
        ),
        messageHoles: [PeerId.Namespace: [MessageId.Namespace: Set<MessageTags>]],
        upgradedMessageHoles: [PeerId.Namespace: [MessageId.Namespace: Set<MessageTags>]],
        messageThreadHoles: @escaping (PeerId.Namespace, Int64?) -> [MessageId.Namespace]?,
        existingMessageTags: MessageTags,
        messageTagsWithSummary: MessageTags,
        existingGlobalMessageTags: GlobalMessageTags,
        peerNamespacesRequiringMessageTextIndex: [PeerId.Namespace],
        peerSummaryCounterTags: @escaping (Peer, Bool) -> PeerSummaryCounterTags,
        peerSummaryIsThreadBased: @escaping (Peer, Peer?) -> (value: Bool, threadsArePeers: Bool),
        additionalChatListIndexNamespace: MessageId.Namespace?,
        messageNamespacesRequiringGroupStatsValidation: Set<MessageId.Namespace>,
        defaultMessageNamespaceReadStates: [MessageId.Namespace: PeerReadState],
        chatMessagesNamespaces: Set<MessageId.Namespace>,
        getGlobalNotificationSettings: @escaping (Transaction) -> PostboxGlobalNotificationSettings?,
        defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings,
        mergeMessageAttributes: @escaping (_ previous: [MessageAttribute], _ previousText: String, _ updated: inout [MessageAttribute], _ updatedText: String) -> Void,
        decodeMessageThreadInfo: @escaping (CodableEntry) -> Message.AssociatedThreadInfo?,
        decodeAutoremoveTimeout: @escaping (CachedPeerData) -> Int32?,
        decodeDisplayPeerAsRegularChat: @escaping (CachedPeerData) -> Bool,
        isPeerUpgradeMessage: @escaping (Message) -> Bool,
        automaticThreadIndexInfo: @escaping (PeerId, Int64) -> StoredMessageHistoryThreadInfo?,
        customTagsFromAttributes: @escaping ([MessageAttribute]) -> [MemoryBuffer],
        displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey,
        messageCounterNamespace: MessageId.Namespace = 0,
        messageCounterKinds: @escaping (MessageId, [MessageAttribute], [Media]) -> MessageCounterKind = { _, _, _ in [] },
        legacyMessageCounterTags: [MessageCounterKind: MessageTags] = [:],
        messageCounterKeptKinds: @escaping (PeerId, Peer?, Int64?) -> MessageCounterKind = { _, _, _ in [.mention, .reaction, .pollVote] },
        messageCounterPendingReads: [PendingMessageActionType: MessageCounterKind] = [:],
        messageCounterKeptOutVersion: @escaping (MessageCounterKind, [MessageAttribute], [Media]) -> ([MessageAttribute], [Media]) = { _, attributes, media in (attributes, media) },
        messageHistoryAnchoredNamespaces: [PeerId.Namespace: Set<MessageId.Namespace>] = [:],
        initialMessageHistoryAnchor: @escaping (Transaction, PeerId, MessageId.Namespace) -> MessageHistoryAnchor = { _, _, _ in .none },
        storedMessageHistoryAnchor: @escaping (Transaction, PeerId, MessageId.Namespace, MessageHistoryAnchor) -> MessageHistoryAnchor = { _, _, _, anchor in anchor }
    ) {
        self.globalMessageIdsPeerIdNamespaces = globalMessageIdsPeerIdNamespaces
        self.initializeChatListWithHole = initializeChatListWithHole
        self.messageHoles = messageHoles
        self.upgradedMessageHoles = upgradedMessageHoles
        self.messageThreadHoles = messageThreadHoles
        self.messageTagsWithSummary = messageTagsWithSummary
        self.existingGlobalMessageTags = existingGlobalMessageTags
        self.peerNamespacesRequiringMessageTextIndex = peerNamespacesRequiringMessageTextIndex
        self.peerSummaryCounterTags = peerSummaryCounterTags
        self.peerSummaryIsThreadBased = peerSummaryIsThreadBased
        self.additionalChatListIndexNamespace = additionalChatListIndexNamespace
        self.messageNamespacesRequiringGroupStatsValidation = messageNamespacesRequiringGroupStatsValidation
        self.defaultMessageNamespaceReadStates = defaultMessageNamespaceReadStates
        self.chatMessagesNamespaces = chatMessagesNamespaces
        self.getGlobalNotificationSettings = getGlobalNotificationSettings
        self.defaultGlobalNotificationSettings = defaultGlobalNotificationSettings
        self.mergeMessageAttributes = mergeMessageAttributes
        self.decodeMessageThreadInfo = decodeMessageThreadInfo
        self.decodeAutoremoveTimeout = decodeAutoremoveTimeout
        self.decodeDisplayPeerAsRegularChat = decodeDisplayPeerAsRegularChat
        self.isPeerUpgradeMessage = isPeerUpgradeMessage
        self.automaticThreadIndexInfo = automaticThreadIndexInfo
        self.customTagsFromAttributes = customTagsFromAttributes
        self.displaySavedMessagesAsTopicListPreferencesKey = displaySavedMessagesAsTopicListPreferencesKey
        self.messageCounterNamespace = messageCounterNamespace
        self.messageCounterKinds = messageCounterKinds
        self.legacyMessageCounterTags = legacyMessageCounterTags
        self.messageCounterKeptKinds = messageCounterKeptKinds
        self.messageCounterPendingReads = messageCounterPendingReads
        self.messageCounterKeptOutVersion = messageCounterKeptOutVersion
        self.messageHistoryAnchoredNamespaces = messageHistoryAnchoredNamespaces
        self.initialMessageHistoryAnchor = initialMessageHistoryAnchor
        self.storedMessageHistoryAnchor = storedMessageHistoryAnchor
    }
}
