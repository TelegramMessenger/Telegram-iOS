import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives


struct PeerChatInfo {
    var notificationSettings: PeerNotificationSettings
}

struct AccountStateChannelState: Equatable {
    var pts: Int32
}

enum PeerLiveTypingDraftUpdateContent {
    case plain(text: String, entities: [MessageTextEntity])
    case rich(RichTextMessageAttribute, [TypingDraftBlockGroup])
}

final class AccountInitialState {
    let state: AuthorizedAccountState.State
    let peerIds: Set<PeerId>
    let channelStates: [PeerId: AccountStateChannelState]
    let peerChatInfos: [PeerId: PeerChatInfo]
    let peerIdsRequiringLocalChatState: Set<PeerId>
    let locallyGeneratedMessageTimestamps: [PeerId: [(MessageId.Namespace, Int32)]]
    let channelsToPollExplicitely: Set<PeerId>
    
    init(state: AuthorizedAccountState.State, peerIds: Set<PeerId>, peerIdsRequiringLocalChatState: Set<PeerId>, channelStates: [PeerId: AccountStateChannelState], peerChatInfos: [PeerId: PeerChatInfo], locallyGeneratedMessageTimestamps: [PeerId: [(MessageId.Namespace, Int32)]], channelsToPollExplicitely: Set<PeerId>) {
        self.state = state
        self.peerIds = peerIds
        self.channelStates = channelStates
        self.peerIdsRequiringLocalChatState = peerIdsRequiringLocalChatState
        self.peerChatInfos = peerChatInfos
        self.locallyGeneratedMessageTimestamps = locallyGeneratedMessageTimestamps
        self.channelsToPollExplicitely = channelsToPollExplicitely
    }
}

enum AccountStateUpdatePinnedItemIdsOperation {
    case pin(PinnedItemId)
    case unpin(PinnedItemId)
    case reorder([PinnedItemId])
    case sync
}

enum AccountStateUpdateStickerPacksOperation {
    case add(Api.messages.StickerSet)
    case reorder(SynchronizeInstalledStickerPacksOperationNamespace, [Int64])
    case reorderToTop(SynchronizeInstalledStickerPacksOperationNamespace, [Int64])
    case sync
}

enum AccountStateNotificationSettingsSubject {
    case peer(peerId: PeerId, threadId: Int64?)
}

enum AccountStateGlobalNotificationSettingsSubject {
    case privateChats
    case groups
    case channels
}

struct UpdatedApiPresence {
    var status: Api.UserStatus
    var isMin: Bool
    
    init(status: Api.UserStatus, isMin: Bool) {
        self.status = status
        self.isMin = isMin
    }
}

/// How `updateMessageWidgetData` changes one of a message widget's two states (upstream integration.md): a field it
/// leaves out is unchanged, an empty one clears it (stored as none, as a message parsed without it), any other replaces it.
enum MessageWidgetDataChange: Equatable {
    case unchanged
    case set(Data?)
}

func messageWidgetDataChange(_ text: String?) -> MessageWidgetDataChange {
    guard let text else {
        return .unchanged
    }
    return .set(text.isEmpty ? nil : Data(text.utf8))
}

enum AccountStateMutationOperation {
    case AddMessages([StoreMessage], AddMessagesLocation)
    case AddScheduledMessages([StoreMessage])
    case AddQuickReplyMessages([StoreMessage])
    case DeleteMessagesWithGlobalIds([Int32])
    case DeleteMessages([MessageId])
    case EditMessage(MessageId, StoreMessage)
    case UpsertEphemeralReplacement(MessageId, StoreMessage)
    case DeleteEphemeralMessages(PeerId, [Int32])
    /// The message the update names, with its topic, when it names one (`updateMessagePoll`'s `peer`, `msg_id`).
    case UpdateMessagePoll(MediaId, Api.Poll?, Api.PollResults, MessageId?, Int64?)
    case UpdateMessageReactions(MessageId, Int64?, Api.MessageReactions, Int32?)
    case UpdateMedia(MediaId, Media?)
    case ReadInbox(MessageId)
    case ReadOutbox(MessageId, Int32?)
    case ResetReadState(peerId: PeerId, namespace: MessageId.Namespace, maxIncomingReadId: MessageId.Id, maxOutgoingReadId: MessageId.Id, maxKnownId: MessageId.Id, count: Int32, markedUnread: Bool?)
    case ResetIncomingReadState(groupId: PeerGroupId, peerId: PeerId, namespace: MessageId.Namespace, maxIncomingReadId: MessageId.Id, count: Int32, pts: Int32)
    case UpdatePeerChatUnreadMark(PeerId, Int64?, MessageId.Namespace, Bool)
    /// The unread counters of a chat (or a thread) an answer resets (`writeServerMessageCounters`, `.reset`): its top
    /// message, its counts and every message of it the answer carried, which the reset learns.
    case ResetMessageCounters(PeerId, Int64?, MessageId.Id, ServerMessageCounters, [MessageId.Id])
    /// The counter keys of these messages' chats and threads forgotten (`forgetMessageCounter`): one batch gave each its
    /// counter state both with and without a pts, so which one is newer is lost (confirmed means exact, D7).
    case ForgetMessageCounters([MessageId])
    /// Every counter key of this channel and its threads forgotten (`forgetChannelMessageCountersOnTooLong`): an
    /// `updateChannelTooLong` named it, so updates of it without a pts may be lost.
    case ForgetChannelMessageCounters(PeerId)
    case UpdateState(AuthorizedAccountState.State)
    case UpdateChannelState(PeerId, Int32)
    case UpdateChannelInvalidationPts(PeerId, Int32)
    case UpdateChannelSynchronizedUntilMessage(PeerId, MessageId.Id)
    case UpdateNotificationSettings(AccountStateNotificationSettingsSubject, TelegramPeerNotificationSettings)
    case UpdateGlobalNotificationSettings(AccountStateGlobalNotificationSettingsSubject, MessageNotificationSettings)
    case MergeApiChats([Api.Chat])
    case UpdatePeer(PeerId, (Peer?) -> Peer?)
    case UpdateCachedPeerData(PeerId, (CachedPeerData?) -> CachedPeerData?)
    case UpdateMessagesPinned([MessageId], Bool)
    case MergeApiUsers([Api.User])
    case MergePeerPresences([PeerId: UpdatedApiPresence], Bool)
    case UpdateSecretChat(chat: Api.EncryptedChat, timestamp: Int32)
    case AddSecretMessages([Api.EncryptedMessage])
    case ReadSecretOutbox(peerId: PeerId, maxTimestamp: Int32, actionTimestamp: Int32)
    case AddPeerInputActivity(chatPeerId: PeerActivitySpace, peerId: PeerId?, activity: PeerInputActivity?)
    case AddPeerLiveTypingDraftUpdate(peerAndThreadId: PeerAndThreadId, id: Int64, timestamp: Int32, peerId: PeerId, canStop: Bool, keepOnStop: Bool, content: PeerLiveTypingDraftUpdateContent)
    case AddPeerLiveTypingDraftStop(peerAndThreadId: PeerAndThreadId, randomId: Int64, timestamp: Int32)
    case UpdatePinnedItemIds(PeerGroupId, AccountStateUpdatePinnedItemIdsOperation)
    case UpdatePinnedSavedItemIds(AccountStateUpdatePinnedItemIdsOperation)
    /// An answer's `topics` applied to the stored topics (`refreshStoredForumTopics`): the messages and the one chat the
    /// answer is about, when it is one chat's, say whose topic a deleted one was.
    case RefreshStoredForumTopics([Api.ForumTopic], [StoreMessage], PeerId?)
    case UpdatePinnedTopic(peerId: PeerId, threadId: Int64, isPinned: Bool)
    case UpdatePinnedTopicOrder(peerId: PeerId, threadIds: [Int64])
    case EditForumTopic(peerId: PeerId, threadId: Int64, components: [TelegramMediaActionType.ForumTopicEditComponent])
    case ReadMessageContents(peerIdsAndMessageIds: (PeerId?, Int64?, [Int32]), date: Int32?)
    case UpdateMessageImpressionCount(MessageId, Int32)
    case UpdateInstalledStickerPacks(AccountStateUpdateStickerPacksOperation)
    case UpdateRecentGifs
    /// A server draft (`updateDraftMessage`): the chat, its thread, the draft (nil: cleared) and the server's date of it,
    /// nil when the update has none.
    case UpdateChatInputState(PeerId, Int64?, SynchronizeableChatInputState?, Int32?)
    /// A chat's AI composer style as a server draft carries it (`ai_style`; nil: none).
    case UpdateAiComposeChatStyle(PeerId, AiComposeChatStyle?)
    case UpdateCall(Api.PhoneCall)
    case AddCallSignalingData(Int64, Data)
    case UpdateLangPack(String, Api.LangPackDifference?)
    case UpdateMinAvailableMessage(MessageId)
    case UpdatePeerChatInclusion(peerId: PeerId, groupId: PeerGroupId, changedGroup: Bool)
    case RaiseChatListMinTimestamp(peerId: PeerId, timestamp: Int32)
    case RestoreChatListMinTimestamp(peerId: PeerId)
    case UpdateTheme(TelegramTheme)
    case SyncChatListFilters
    case UpdateChatListFilterOrder(order: [Int32])
    case UpdateChatListFilter(id: Int32, filter: Api.DialogFilter?)
    case UpdateReadThread(peerId: PeerId, threadId: Int64, readMaxId: Int32, isIncoming: Bool, mainChannelMessage: MessageId?)
    case UpdateGroupCallParticipants(id: Int64, accessHash: Int64, participants: [Api.GroupCallParticipant], version: Int32)
    case UpdateGroupCall(peerId: PeerId?, call: Api.GroupCall)
    case UpdateGroupCallChainBlocks(id: Int64, accessHash: Int64, subChainId: Int32, blocks: [Data], nextOffset: Int32)
    case UpdateGroupCallMessage(id: Int64, authorId: PeerId, isFromAdmin: Bool, messageId: Int32, text: Api.TextWithEntities, date: Int32, paidMessageStars: Int64?)
    case UpdateGroupCallOpaqueMessage(id: Int64, authorId: PeerId, data: Data)
    case UpdateAutoremoveTimeout(peer: Api.Peer, value: CachedPeerAutoremoveTimeout.Value?)
    case UpdateAttachMenuBots
    case UpdateAudioTranscription(messageId: MessageId, id: Int64, isPending: Bool, text: String, timestamps: [AudioTranscriptionMessageAttribute.Timestamp])
    case UpdateConfig
    case UpdateExtendedMedia(MessageId, [Api.MessageExtendedMedia])
    case UpdateMessageWidgetData(MessageId, chatData: MessageWidgetDataChange, publicData: MessageWidgetDataChange, publicDataHash: Int64?)
    case ResetForumTopic(topicId: PeerAndBoundThreadId, data: StoreMessageHistoryThreadData, pts: Int32?)
    case UpdateStory(peerId: PeerId, story: Api.StoryItem)
    case UpdateReadStories(peerId: PeerId, maxId: Int32)
    case UpdateStoryStealthMode(data: Api.StoriesStealthMode)
    case UpdateStorySentReaction(peerId: PeerId, id: Int32, reaction: Api.Reaction)
    case UpdateStoryExtendedMedia(peerId: PeerId, id: Int32, extendedMedia: [Api.MessageExtendedMedia])
    case UpdateNewAuthorization(isUnconfirmed: Bool, hash: Int64, date: Int32, device: String, location: String)
    case UpdateNewBotConnection(confirmed: Bool, botId: PeerId, date: Int32?, device: String?, location: String?)
    case UpdateWebBrowserSettings(openExternalBrowser: Bool)
    case UpdateWebBrowserException(openExternalBrowser: Bool?, delete: Bool, exception: AccountWebBrowserException)
    case UpdateWallpaper(peerId: PeerId, wallpaper: TelegramWallpaper?)
    case UpdateStarsBalance(peerId: PeerId, currency: CurrencyAmount.Currency, balance: StarsAmount)
    case UpdateWalletState(Api.WalletState)
    case UpdateAgentSettings(EngineAgentSettings)
    case UpdateWalletTransfer(Api.Update)
    case UpdateWalletTonConnectEvent(WalletTonConnectEvent)
    case UpdateStarsRevenueStatus(peerId: PeerId, status: StarsRevenueStats.Balances)
    case UpdateStarsReactionsDefaultPrivacy(privacy: TelegramPaidReactionPrivacy)
    case ReportMessageDelivery([MessageId])
    case UpdateMonoForumNoPaidException(peerId: PeerId, threadId: Int64, isFree: Bool)
    case UpdateReadFeed(filterId: Int32, maxPosition: EngineFeedPosition)
    /// News's settings from another session (`updateForYouSettings`), stored whole.
    case UpdateFeedSettings(EngineFeedSettings)
    case UpdateStarGiftAuctionState(giftId: Int64, state: GiftAuctionContext.State.AuctionState)
    case UpdateStarGiftAuctionMyState(giftId: Int64, state: GiftAuctionContext.State.MyState)
    case UpdateEmojiGameInfo(info: EmojiGameInfo)
}

enum StateResetForumTopics {
    case result(LoadMessageHistoryThreadsResult)
    case error(PeerId)
}

struct ReferencedReplyMessageIds {
    var targetIdsBySourceId: [MessageId: MessageId] = [:]
    
    var isEmpty: Bool {
        return self.targetIdsBySourceId.isEmpty
    }
    
    mutating func add(sourceId: MessageId, targetId: MessageId) {
        if self.targetIdsBySourceId[targetId] == nil {
            self.targetIdsBySourceId[targetId] = sourceId
        }
    }
    
    mutating func formUnion(_ other: ReferencedReplyMessageIds) {
        for (targetId, sourceId) in other.targetIdsBySourceId {
            if self.targetIdsBySourceId[targetId] == nil {
                self.targetIdsBySourceId[targetId] = sourceId
            }
        }
    }
    
    func subtractingStoredIds(_ ids: Set<MessageId>) -> ReferencedReplyMessageIds {
        var result = ReferencedReplyMessageIds()
        for (targetId, sourceId) in self.targetIdsBySourceId {
            if !ids.contains(targetId) {
                result.add(sourceId: sourceId, targetId: targetId)
            }
        }
        return result
    }
}

enum UpdatesStoredStory {
    case item(Stories.Item)
    case placeholder(Stories.Placeholder)
    case deleted
}

struct AccountMutableState {
    let initialState: AccountInitialState
    let branchOperationIndex: Int
    
    var operations: [AccountStateMutationOperation] = []
    
    var state: AuthorizedAccountState.State
    var peers: [PeerId: Peer]
    var apiChats: [PeerId: Api.Chat]
    var channelStates: [PeerId: AccountStateChannelState]
    var peerChatInfos: [PeerId: PeerChatInfo]
    var referencedReplyMessageIds: ReferencedReplyMessageIds
    var referencedGeneralMessageIds: Set<MessageId>
    var storedMessages: Set<MessageId>
    var readInboxMaxIds: [PeerId: MessageId]
    /// The peer namespaces that get a hole above their stored top message when this state is replayed
    /// (`setNeedsHoleFromPreviousState`; `ReplayPrepass.prepare` reads each top after it stores the pre-cached stories,
    /// before the replay applies any operation). Not persisted.
    var namespacesWithHolesFromPreviousState: [PeerId: Set<MessageId.Namespace>]
    var updatedOutgoingUniqueMessageIds: [Int64: Int32]
    var storedStories: [StoryId: UpdatesStoredStory]
    var sentScheduledMessageIds: Set<MessageId>
    
    var resetForumTopicLists: [PeerId: StateResetForumTopics] = [:]
    /// The forum topics the answers this state was built from carried in full (`addAnswerForumTopics`: a difference,
    /// a channel difference, a channel reset's dialogs). `resolveForumThreads` takes a missing topic's info from here
    /// instead of requesting it. A branch starts with its parent's; `merge` takes the branch's. Not persisted.
    var answerForumTopics: [PeerAndBoundThreadId: StoreMessageHistoryThreadData] = [:]
    
    var storedMessagesByPeerIdAndTimestamp: [PeerId: Set<MessageIndex>]
    var displayAlerts: [(text: String, isDropAuth: Bool)] = []
    var dismissBotWebViews: [Int64] = []
    var joinChatWebViewDecisions: [JoinChatWebViewDecision] = []
    
    var insertedPeers: [PeerId: Peer] = [:]
    
    var preCachedResources: [(MediaResource, Data)] = []
    var preCachedStories: [StoryId: Api.StoryItem] = [:]
    /// The mark of the pinned lists' server writes when this state was read from the store (`initialStateWithPeerIds`),
    /// for a pushed pinned order (`setServerPinnedItemIds(since:)`; owner, 2026-11-05: "Epoch guard, both
    /// (Recommended)"). Nil for a state not read from the store.
    var pinnedItemsWriteMark: Int64?
    
    var updatedMaxMessageId: Int32?
    var updatedQts: Int32?
    
    var externallyUpdatedPeerId = Set<PeerId>()
    
    var authorizationListUpdated: Bool = false
    
    init(initialState: AccountInitialState, initialPeers: [PeerId: Peer], initialReferencedReplyMessageIds: ReferencedReplyMessageIds, initialReferencedGeneralMessageIds: Set<MessageId>, initialStoredMessages: Set<MessageId>, initialStoredStories: [StoryId: UpdatesStoredStory], initialReadInboxMaxIds: [PeerId: MessageId], storedMessagesByPeerIdAndTimestamp: [PeerId: Set<MessageIndex>], initialSentScheduledMessageIds: Set<MessageId>) {
        self.initialState = initialState
        self.state = initialState.state
        self.peers = initialPeers
        self.apiChats = [:]
        self.referencedReplyMessageIds = initialReferencedReplyMessageIds
        self.referencedGeneralMessageIds = initialReferencedGeneralMessageIds
        self.storedMessages = initialStoredMessages
        self.storedStories = initialStoredStories
        self.sentScheduledMessageIds = initialSentScheduledMessageIds
        self.readInboxMaxIds = initialReadInboxMaxIds
        self.channelStates = initialState.channelStates
        self.peerChatInfos = initialState.peerChatInfos
        self.storedMessagesByPeerIdAndTimestamp = storedMessagesByPeerIdAndTimestamp
        self.branchOperationIndex = 0
        self.namespacesWithHolesFromPreviousState = [:]
        self.updatedOutgoingUniqueMessageIds = [:]
    }
    
    init(initialState: AccountInitialState, operations: [AccountStateMutationOperation], state: AuthorizedAccountState.State, peers: [PeerId: Peer], apiChats: [PeerId: Api.Chat], channelStates: [PeerId: AccountStateChannelState], peerChatInfos: [PeerId: PeerChatInfo], referencedReplyMessageIds: ReferencedReplyMessageIds, referencedGeneralMessageIds: Set<MessageId>, storedMessages: Set<MessageId>, storedStories: [StoryId: UpdatesStoredStory], sentScheduledMessageIds: Set<MessageId>, readInboxMaxIds: [PeerId: MessageId], storedMessagesByPeerIdAndTimestamp: [PeerId: Set<MessageIndex>], namespacesWithHolesFromPreviousState: [PeerId: Set<MessageId.Namespace>], updatedOutgoingUniqueMessageIds: [Int64: Int32], branchOperationIndex: Int) {
        self.initialState = initialState
        self.operations = operations
        self.state = state
        self.peers = peers
        self.apiChats = apiChats
        self.channelStates = channelStates
        self.referencedReplyMessageIds = referencedReplyMessageIds
        self.referencedGeneralMessageIds = referencedGeneralMessageIds
        self.storedMessages = storedMessages
        self.storedStories = storedStories
        self.sentScheduledMessageIds = sentScheduledMessageIds
        self.peerChatInfos = peerChatInfos
        self.readInboxMaxIds = readInboxMaxIds
        self.storedMessagesByPeerIdAndTimestamp = storedMessagesByPeerIdAndTimestamp
        self.namespacesWithHolesFromPreviousState = namespacesWithHolesFromPreviousState
        self.updatedOutgoingUniqueMessageIds = updatedOutgoingUniqueMessageIds
        self.branchOperationIndex = branchOperationIndex
    }
    
    /// A copy of this state for one channel poll, joined back with `merge(_:)`. `merge` appends the
    /// branch's operations from `branchOperationIndex` and its alerts, web-view results and pre-cached
    /// resources whole, so those lists start empty here (the initializer leaves them at their empty
    /// defaults): each merged branch would otherwise repeat the parent's.
    func branch() -> AccountMutableState {
        var branch = AccountMutableState(initialState: self.initialState, operations: self.operations, state: self.state, peers: self.peers, apiChats: self.apiChats, channelStates: self.channelStates, peerChatInfos: self.peerChatInfos, referencedReplyMessageIds: self.referencedReplyMessageIds, referencedGeneralMessageIds: self.referencedGeneralMessageIds, storedMessages: self.storedMessages, storedStories: self.storedStories, sentScheduledMessageIds: self.sentScheduledMessageIds, readInboxMaxIds: self.readInboxMaxIds, storedMessagesByPeerIdAndTimestamp: self.storedMessagesByPeerIdAndTimestamp, namespacesWithHolesFromPreviousState: self.namespacesWithHolesFromPreviousState, updatedOutgoingUniqueMessageIds: self.updatedOutgoingUniqueMessageIds, branchOperationIndex: self.operations.count)
        // The branch's operations start with the parent's, whose topics it resolves too.
        branch.answerForumTopics = self.answerForumTopics
        return branch
    }
    
    mutating func merge(_ other: AccountMutableState) {
        self.referencedReplyMessageIds.formUnion(other.referencedReplyMessageIds)
        self.referencedGeneralMessageIds.formUnion(other.referencedGeneralMessageIds)
        
        for (id, story) in other.storedStories {
            self.storedStories[id] = story
        }
        
        self.sentScheduledMessageIds.formUnion(other.sentScheduledMessageIds)
        
        for i in other.branchOperationIndex ..< other.operations.count {
            self.addOperation(other.operations[i])
        }
        for (_, peer) in other.insertedPeers {
            self.peers[peer.id] = peer
        }
        for (_, chat) in other.apiChats {
            self.apiChats[chat.peerId] = chat
        }
        self.preCachedResources.append(contentsOf: other.preCachedResources)
        
        for (id, story) in other.preCachedStories {
            self.preCachedStories[id] = story
        }
        
        self.externallyUpdatedPeerId.formUnion(other.externallyUpdatedPeerId)
        for (peerId, namespaces) in other.namespacesWithHolesFromPreviousState {
            self.namespacesWithHolesFromPreviousState[peerId, default: []].formUnion(namespaces)
        }
        self.updatedOutgoingUniqueMessageIds.merge(other.updatedOutgoingUniqueMessageIds, uniquingKeysWith: { lhs, _ in lhs })
        self.displayAlerts.append(contentsOf: other.displayAlerts)
        self.dismissBotWebViews.append(contentsOf: other.dismissBotWebViews)
        self.joinChatWebViewDecisions.append(contentsOf: other.joinChatWebViewDecisions)
        
        self.resetForumTopicLists.merge(other.resetForumTopicLists, uniquingKeysWith: { lhs, _ in lhs })
        self.answerForumTopics.merge(other.answerForumTopics, uniquingKeysWith: { _, rhs in rhs })
    }
    
    /// Keeps the forum topics an answer carries in full (`threadDataOfFullForumTopics`) for `resolveForumThreads`.
    mutating func addAnswerForumTopics(_ topics: [Api.ForumTopic]?) {
        self.answerForumTopics.merge(threadDataOfFullForumTopics(topics), uniquingKeysWith: { _, rhs in rhs })
    }

    /// Applies the `topics` an answer carries to the topics already stored, deleted ones included
    /// (`.RefreshStoredForumTopics`); `peerId` is the chat the answer is about when it is one chat's.
    mutating func addRefreshStoredForumTopics(_ topics: [Api.ForumTopic]?, messages: [StoreMessage], peerId: PeerId?) {
        if let topics, !topics.isEmpty {
            self.addOperation(.RefreshStoredForumTopics(topics, messages, peerId))
        }
    }
    
    mutating func addPreCachedResource(_ resource: MediaResource, data: Data) {
        self.preCachedResources.append((resource, data))
    }
    
    mutating func addPreCachedStory(id: StoryId, story: Api.StoryItem) {
        self.preCachedStories[id] = story
    }
    
    mutating func addExternallyUpdatedPeerId(_ peerId: PeerId) {
        self.externallyUpdatedPeerId.insert(peerId)
    }
    
    mutating func addMessages(_ messages: [StoreMessage], location: AddMessagesLocation) {
        self.addOperation(.AddMessages(messages, location))
    }
    
    mutating func addScheduledMessages(_ messages: [StoreMessage]) {
        self.addOperation(.AddScheduledMessages(messages))
    }
    
    mutating func addQuickReplyMessages(_ messages: [StoreMessage]) {
        self.addOperation(.AddQuickReplyMessages(messages))
    }
    
    mutating func addDisplayAlert(_ text: String, isDropAuth: Bool) {
        self.displayAlerts.append((text: text, isDropAuth: isDropAuth))
    }

    mutating func addDismissWebView(_ queryId: Int64) {
        self.dismissBotWebViews.append(queryId)
    }

    mutating func addJoinChatWebViewDecision(_ decision: JoinChatWebViewDecision) {
        self.joinChatWebViewDecisions.append(decision)
    }

    mutating func deleteMessagesWithGlobalIds(_ globalIds: [Int32]) {
        self.addOperation(.DeleteMessagesWithGlobalIds(globalIds))
    }
    
    mutating func deleteMessages(_ messageIds: [MessageId]) {
        self.addOperation(.DeleteMessages(messageIds))
    }
    
    mutating func addSentScheduledMessageIds(_ messageIds: [MessageId]) {
        self.sentScheduledMessageIds.formUnion(messageIds)
    }
    
    mutating func editMessage(_ id: MessageId, message: StoreMessage) {
        self.addOperation(.EditMessage(id, message))
    }

    mutating func upsertEphemeralReplacement(anchorId: MessageId, message: StoreMessage) {
        self.addOperation(.UpsertEphemeralReplacement(anchorId, message))
    }

    mutating func deleteEphemeralMessages(peerId: PeerId, ids: [Int32]) {
        self.addOperation(.DeleteEphemeralMessages(peerId, ids))
    }
    
    mutating func updateMessagePoll(_ id: MediaId, poll: Api.Poll?, results: Api.PollResults, messageId: MessageId?, threadId: Int64?) {
        self.addOperation(.UpdateMessagePoll(id, poll, results, messageId, threadId))
    }
    
    mutating func updateMessageReactions(_ messageId: MessageId, threadId: Int64?, reactions: Api.MessageReactions, eventTimestamp: Int32?) {
        self.addOperation(.UpdateMessageReactions(messageId, threadId, reactions, eventTimestamp))
    }
        
    mutating func updateMedia(_ id: MediaId, media: Media?) {
        self.addOperation(.UpdateMedia(id, media))
    }
    
    mutating func readInbox(_ messageId: MessageId) {
        self.addOperation(.ReadInbox(messageId))
    }
    
    mutating func readOutbox(_ messageId: MessageId, timestamp: Int32?) {
        self.addOperation(.ReadOutbox(messageId, timestamp))
    }
    
    mutating func readThread(peerId: PeerId, threadId: Int64, readMaxId: Int32, isIncoming: Bool, mainChannelMessage: MessageId?) {
        self.addOperation(.UpdateReadThread(peerId: peerId, threadId: threadId, readMaxId: readMaxId, isIncoming: isIncoming, mainChannelMessage: mainChannelMessage))
    }
    
    mutating func updateGroupCallParticipants(id: Int64, accessHash: Int64, participants: [Api.GroupCallParticipant], version: Int32) {
        self.addOperation(.UpdateGroupCallParticipants(id: id, accessHash: accessHash, participants: participants, version: version))
    }
    
    mutating func updateGroupCall(peerId: PeerId?, call: Api.GroupCall) {
        self.addOperation(.UpdateGroupCall(peerId: peerId, call: call))
    }
    
    mutating func updateGroupCallChainBlocks(id: Int64, accessHash: Int64, subChainId: Int32, blocks: [Data], nextOffset: Int32) {
        self.addOperation(.UpdateGroupCallChainBlocks(id: id, accessHash: accessHash, subChainId: subChainId, blocks: blocks, nextOffset: nextOffset))
    }
    
    mutating func updateGroupCallMessage(id: Int64, authorId: PeerId, isFromAdmin: Bool, messageId: Int32, text: Api.TextWithEntities, date: Int32, paidMessageStars: Int64?) {
        self.addOperation(.UpdateGroupCallMessage(id: id, authorId: authorId, isFromAdmin: isFromAdmin, messageId: messageId, text: text, date: date, paidMessageStars: paidMessageStars))
    }
    
    mutating func updateGroupCallOpaqueMessage(id: Int64, authorId: PeerId, data: Data) {
        self.addOperation(.UpdateGroupCallOpaqueMessage(id: id, authorId: authorId, data: data))
    }
    
    mutating func updateAutoremoveTimeout(peer: Api.Peer, value: CachedPeerAutoremoveTimeout.Value?) {
        self.addOperation(.UpdateAutoremoveTimeout(peer: peer, value: value))
    }
    
    mutating func resetReadState(_ peerId: PeerId, namespace: MessageId.Namespace, maxIncomingReadId: MessageId.Id, maxOutgoingReadId: MessageId.Id, maxKnownId: MessageId.Id, count: Int32, markedUnread: Bool?) {
        self.addOperation(.ResetReadState(peerId: peerId, namespace: namespace, maxIncomingReadId: maxIncomingReadId, maxOutgoingReadId: maxOutgoingReadId, maxKnownId: maxKnownId, count: count, markedUnread: markedUnread))
    }
    
    mutating func resetIncomingReadState(groupId: PeerGroupId, peerId: PeerId, namespace: MessageId.Namespace, maxIncomingReadId: MessageId.Id, count: Int32, pts: Int32) {
        self.addOperation(.ResetIncomingReadState(groupId: groupId, peerId: peerId, namespace: namespace, maxIncomingReadId: maxIncomingReadId, count: count, pts: pts))
    }
    
    mutating func updatePeerChatUnreadMark(_ peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, value: Bool) {
        self.addOperation(.UpdatePeerChatUnreadMark(peerId, threadId, namespace, value))
    }
    
    mutating func resetMessageCounters(_ peerId: PeerId, threadId: Int64?, topMessageId: MessageId.Id, counters: ServerMessageCounters, answerMessageIds: [MessageId.Id]) {
        self.addOperation(.ResetMessageCounters(peerId, threadId, topMessageId, counters, answerMessageIds))
    }

    mutating func forgetMessageCounters(_ ids: [MessageId]) {
        self.addOperation(.ForgetMessageCounters(ids))
    }

    mutating func forgetChannelMessageCounters(_ peerId: PeerId) {
        self.addOperation(.ForgetChannelMessageCounters(peerId))
    }
    
    mutating func updateState(_ state: AuthorizedAccountState.State) {
        if self.initialState.state.qts != state.qts {
            self.updatedQts = state.qts
        }
        self.addOperation(.UpdateState(state))
    }
    
    mutating func updateChannelState(_ peerId: PeerId, pts: Int32) {
        self.addOperation(.UpdateChannelState(peerId, pts))
    }
    
    mutating func updateChannelInvalidationPts(_ peerId: PeerId, invalidationPts: Int32) {
        self.addOperation(.UpdateChannelInvalidationPts(peerId, invalidationPts))
    }
    
    mutating func updateChannelSynchronizedUntilMessage(_ peerId: PeerId, id: MessageId.Id) {
        self.addOperation(.UpdateChannelSynchronizedUntilMessage(peerId, id))
    }
    
    mutating func updateNotificationSettings(_ subject: AccountStateNotificationSettingsSubject, notificationSettings: TelegramPeerNotificationSettings) {
        self.addOperation(.UpdateNotificationSettings(subject, notificationSettings))
    }
    
    mutating func updateGlobalNotificationSettings(_ subject: AccountStateGlobalNotificationSettingsSubject, notificationSettings: MessageNotificationSettings) {
        self.addOperation(.UpdateGlobalNotificationSettings(subject, notificationSettings))
    }
    
    mutating func setNeedsHoleFromPreviousState(peerId: PeerId, namespace: MessageId.Namespace) {
        self.namespacesWithHolesFromPreviousState[peerId, default: []].insert(namespace)
    }
    
    func isPeerForum(peerId: PeerId) -> Bool {
        if let peer = self.peers[peerId] {
            return peer.isForum
        } else if let chat = self.apiChats[peerId] {
            if let channel = parseTelegramGroupOrChannel(chat: chat) {
                return channel.isForumOrMonoForum
            } else {
                return false
            }
        } else {
            Logger.shared.log("AccountIntermediateState", "isPeerForum undefinded for \(peerId)")
            return false
        }
    }
    
    mutating func mergeChats(_ chats: [Api.Chat]) {
        self.addOperation(.MergeApiChats(chats))
        for chat in chats {
            self.apiChats[chat.peerId] = chat
        }
        
        for chat in chats {
            switch chat {
                case let .channel(channelData):
                    let participantsCount = channelData.participantsCount
                    if let participantsCount = participantsCount {
                        self.addOperation(.UpdateCachedPeerData(chat.peerId, { current in
                            var previous: CachedChannelData
                            if let current = current as? CachedChannelData {
                                previous = current
                            } else {
                                previous = CachedChannelData()
                            }
                            return previous.withUpdatedParticipantsSummary(previous.participantsSummary.withUpdatedMemberCount(participantsCount))
                        }))
                    }
                default:
                    break
            }
        }
    }
    
    mutating func updatePeer(_ id: PeerId, _ f: @escaping (Peer?) -> Peer?) {
        self.addOperation(.UpdatePeer(id, f))
    }
    
    mutating func updateCachedPeerData(_ id: PeerId, _ f: @escaping (CachedPeerData?) -> CachedPeerData?) {
        self.addOperation(.UpdateCachedPeerData(id, f))
    }
    
    mutating func updateMessagesPinned(ids: [MessageId], pinned: Bool) {
        self.addOperation(.UpdateMessagesPinned(ids, pinned))
    }
    
    mutating func updateLangPack(langCode: String, difference: Api.LangPackDifference?) {
        self.addOperation(.UpdateLangPack(langCode, difference))
    }
    
    mutating func updateMinAvailableMessage(_ id: MessageId) {
        self.addOperation(.UpdateMinAvailableMessage(id))
    }
    
    mutating func updatePeerChatInclusion(peerId: PeerId, groupId: PeerGroupId, changedGroup: Bool) {
        self.addOperation(.UpdatePeerChatInclusion(peerId: peerId, groupId: groupId, changedGroup: changedGroup))
    }

    /// Sorts a channel's dialog at `timestamp`, the date of the message an `updateChannelTooLong` stood for, until the
    /// channel's reset (or a poll) is replayed and `restoreChatListMinTimestamp` puts its join date back.
    mutating func raiseChatListMinTimestamp(peerId: PeerId, timestamp: Int32) {
        self.addOperation(.RaiseChatListMinTimestamp(peerId: peerId, timestamp: timestamp))
    }

    /// Puts a channel's chat-list minimum timestamp back to its join date after `raiseChatListMinTimestamp`.
    mutating func restoreChatListMinTimestamp(peerId: PeerId) {
        self.addOperation(.RestoreChatListMinTimestamp(peerId: peerId))
    }
            
    mutating func updateTheme(_ theme: TelegramTheme) {
        self.addOperation(.UpdateTheme(theme))
    }
    
    mutating func updateWallpaper(peerId: PeerId, wallpaper: TelegramWallpaper?) {
        self.addOperation(.UpdateWallpaper(peerId: peerId, wallpaper: wallpaper))
    }
    
    mutating func mergeUsers(_ users: [Api.User]) {
        self.addOperation(.MergeApiUsers(users))
        
        var presences: [PeerId: UpdatedApiPresence] = [:]
        for user in users {
            switch user {
            case let .user(userData):
                let (id, status) = (userData.id, userData.status)
                let isMin = (userData.flags & (1 << 20)) != 0
                if let status = status {
                    presences[PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))] = UpdatedApiPresence(status: status, isMin: isMin)
                }
                break
            case .userEmpty:
                break
            }
        }
        if !presences.isEmpty {
            self.addOperation(.MergePeerPresences(presences, false))
        }
    }
    
    mutating func mergePeerPresences(_ presences: [PeerId: Api.UserStatus], explicit: Bool) {
        self.addOperation(.MergePeerPresences(presences.mapValues({ UpdatedApiPresence(status: $0, isMin: false) }), explicit))
    }
    
    mutating func updateSecretChat(chat: Api.EncryptedChat, timestamp: Int32) {
        self.addOperation(.UpdateSecretChat(chat: chat, timestamp: timestamp))
    }
    
    mutating func addSecretMessages(_ messages: [Api.EncryptedMessage]) {
        self.addOperation(.AddSecretMessages(messages))
    }
    
    mutating func readSecretOutbox(peerId: PeerId, timestamp: Int32, actionTimestamp: Int32) {
        self.addOperation(.ReadSecretOutbox(peerId: peerId, maxTimestamp: timestamp, actionTimestamp: actionTimestamp))
    }
    
    mutating func addPeerInputActivity(chatPeerId: PeerActivitySpace, peerId: PeerId?, activity: PeerInputActivity?) {
        self.addOperation(.AddPeerInputActivity(chatPeerId: chatPeerId, peerId: peerId, activity: activity))
    }
    
    mutating func addPeerLiveTypingDraftUpdate(peerAndThreadId: PeerAndThreadId, id: Int64, timestamp: Int32, peerId: PeerId, canStop: Bool, keepOnStop: Bool, content: PeerLiveTypingDraftUpdateContent) {
        self.addOperation(.AddPeerLiveTypingDraftUpdate(peerAndThreadId: peerAndThreadId, id: id, timestamp: timestamp, peerId: peerId, canStop: canStop, keepOnStop: keepOnStop, content: content))
    }

    mutating func addPeerLiveTypingDraftStop(peerAndThreadId: PeerAndThreadId, randomId: Int64, timestamp: Int32) {
        self.addOperation(.AddPeerLiveTypingDraftStop(peerAndThreadId: peerAndThreadId, randomId: randomId, timestamp: timestamp))
    }
    
    mutating func addUpdatePinnedItemIds(groupId: PeerGroupId, operation: AccountStateUpdatePinnedItemIdsOperation) {
        self.addOperation(.UpdatePinnedItemIds(groupId, operation))
    }
    
    mutating func addUpdatePinnedSavedItemIds(operation: AccountStateUpdatePinnedItemIdsOperation) {
        self.addOperation(.UpdatePinnedSavedItemIds(operation))
    }
    
    mutating func addUpdatePinnedTopic(peerId: PeerId, threadId: Int64, isPinned: Bool) {
        self.addOperation(.UpdatePinnedTopic(peerId: peerId, threadId: threadId, isPinned: isPinned))
    }
    
    mutating func addUpdatePinnedTopicOrder(peerId: PeerId, threadIds: [Int64]) {
        self.addOperation(.UpdatePinnedTopicOrder(peerId: peerId, threadIds: threadIds))
    }

    mutating func addEditForumTopic(peerId: PeerId, threadId: Int64, components: [TelegramMediaActionType.ForumTopicEditComponent]) {
        self.addOperation(.EditForumTopic(peerId: peerId, threadId: threadId, components: components))
    }
    
    mutating func addReadMessagesContents(_ peerIdsAndMessageIds: (PeerId?, Int64?, [Int32]), date: Int32?) {
        self.addOperation(.ReadMessageContents(peerIdsAndMessageIds: peerIdsAndMessageIds, date: date))
    }
    
    mutating func addUpdateMessageImpressionCount(id: MessageId, count: Int32) {
        self.addOperation(.UpdateMessageImpressionCount(id, count))
    }
    
    mutating func addUpdateInstalledStickerPacks(_ operation: AccountStateUpdateStickerPacksOperation) {
        self.addOperation(.UpdateInstalledStickerPacks(operation))
    }
    
    mutating func addUpdateRecentGifs() {
        self.addOperation(.UpdateRecentGifs)
    }
    
    mutating func addUpdateChatInputState(peerId: PeerId, threadId: Int64?, state: SynchronizeableChatInputState?, date: Int32?) {
        self.addOperation(.UpdateChatInputState(peerId, threadId, state, date))
    }
    
    mutating func addUpdateAiComposeChatStyle(peerId: PeerId, style: AiComposeChatStyle?) {
        self.addOperation(.UpdateAiComposeChatStyle(peerId, style))
    }
    
    mutating func addUpdateCall(_ call: Api.PhoneCall) {
        self.addOperation(.UpdateCall(call))
    }
    
    mutating func addCallSignalingData(callId: Int64, data: Data) {
        self.addOperation(.AddCallSignalingData(callId, data))
    }
    
    mutating func addSyncChatListFilters() {
        self.addOperation(.SyncChatListFilters)
    }
    
    mutating func addUpdateChatListFilterOrder(order: [Int32]) {
        self.addOperation(.UpdateChatListFilterOrder(order: order))
    }
    
    mutating func addUpdateChatListFilter(id: Int32, filter: Api.DialogFilter?) {
        self.addOperation(.UpdateChatListFilter(id: id, filter: filter))
    }
    
    mutating func addUpdateAttachMenuBots() {
        self.addOperation(.UpdateAttachMenuBots)
    }
    
    mutating func updateAudioTranscription(messageId: MessageId, id: Int64, isPending: Bool, text: String, timestamps: [AudioTranscriptionMessageAttribute.Timestamp]) {
        self.addOperation(.UpdateAudioTranscription(messageId: messageId, id: id, isPending: isPending, text: text, timestamps: timestamps))
    }
    
    mutating func reloadConfig() {
        self.addOperation(.UpdateConfig)
    }
    
    mutating func updateExtendedMedia(_ messageId: MessageId, extendedMedia: [Api.MessageExtendedMedia]) {
        self.addOperation(.UpdateExtendedMedia(messageId, extendedMedia))
    }

    mutating func updateMessageWidgetData(_ messageId: MessageId, chatData: MessageWidgetDataChange, publicData: MessageWidgetDataChange, publicDataHash: Int64?) {
        self.addOperation(.UpdateMessageWidgetData(messageId, chatData: chatData, publicData: publicData, publicDataHash: publicDataHash))
    }
    
    mutating func updateStory(peerId: PeerId, story: Api.StoryItem) {
        self.addOperation(.UpdateStory(peerId: peerId, story: story))
    }
    
    mutating func readStories(peerId: PeerId, maxId: Int32) {
        self.addOperation(.UpdateReadStories(peerId: peerId, maxId: maxId))
    }
    
    mutating func updateStoryStealthMode(_ data: Api.StoriesStealthMode) {
        self.addOperation(.UpdateStoryStealthMode(data: data))
    }
    
    mutating func updateStorySentReaction(peerId: PeerId, id: Int32, reaction: Api.Reaction) {
        self.addOperation(.UpdateStorySentReaction(peerId: peerId, id: id, reaction: reaction))
    }
    
    mutating func updateStoryExtendedMedia(peerId: PeerId, id: Int32, extendedMedia: [Api.MessageExtendedMedia]) {
        self.addOperation(.UpdateStoryExtendedMedia(peerId: peerId, id: id, extendedMedia: extendedMedia))
    }
    
    mutating func updateNewAuthorization(isUnconfirmed: Bool, hash: Int64, date: Int32, device: String, location: String) {
        self.addOperation(.UpdateNewAuthorization(isUnconfirmed: isUnconfirmed, hash: hash, date: date, device: device, location: location))
    }
    
    mutating func updateNewBotConnection(confirmed: Bool, botId: PeerId, date: Int32?, device: String?, location: String?) {
        self.addOperation(.UpdateNewBotConnection(confirmed: confirmed, botId: botId, date: date, device: device, location: location))
    }

    mutating func updateWebBrowserSettings(openExternalBrowser: Bool) {
        self.addOperation(.UpdateWebBrowserSettings(openExternalBrowser: openExternalBrowser))
    }

    mutating func updateWebBrowserException(openExternalBrowser: Bool?, delete: Bool, exception: AccountWebBrowserException) {
        self.addOperation(.UpdateWebBrowserException(openExternalBrowser: openExternalBrowser, delete: delete, exception: exception))
    }
    
    mutating func updateStarsBalance(peerId: PeerId, currency: CurrencyAmount.Currency, balance: StarsAmount) {
        self.addOperation(.UpdateStarsBalance(peerId: peerId, currency: currency, balance: balance))
    }

    mutating func addWalletTransferUpdate(_ update: Api.Update) {
        self.addOperation(.UpdateWalletTransfer(update))
	}

    mutating func addWalletTonConnectEvent(_ event: WalletTonConnectEvent) {
        self.addOperation(.UpdateWalletTonConnectEvent(event))
    }

    mutating func updateWalletState(_ state: Api.WalletState) {
        self.addOperation(.UpdateWalletState(state))
    }

    mutating func updateAgentSettings(_ settings: EngineAgentSettings) {
        self.addOperation(.UpdateAgentSettings(settings))
    }
    
    mutating func updateStarsRevenueStatus(peerId: PeerId, status: StarsRevenueStats.Balances) {
        self.addOperation(.UpdateStarsRevenueStatus(peerId: peerId, status: status))
    }
    
    mutating func updateStarsReactionsDefaultPrivacy(privacy: TelegramPaidReactionPrivacy) {
        self.addOperation(.UpdateStarsReactionsDefaultPrivacy(privacy: privacy))
    }
    
    mutating func addReportMessageDelivery(messageIds: [MessageId]) {
        self.addOperation(.ReportMessageDelivery(messageIds))
    }
    
    mutating func updateMonoForumNoPaidException(peerId: PeerId, threadId: Int64, isFree: Bool) {
        self.addOperation(.UpdateMonoForumNoPaidException(peerId: peerId, threadId: threadId, isFree: isFree))
    }

    mutating func updateReadFeed(filterId: Int32, maxPosition: EngineFeedPosition) {
        self.addOperation(.UpdateReadFeed(filterId: filterId, maxPosition: maxPosition))
    }

    mutating func updateFeedSettings(_ settings: EngineFeedSettings) {
        self.addOperation(.UpdateFeedSettings(settings))
    }
    
    mutating func updateStarGiftAuctionState(giftId: Int64, state: GiftAuctionContext.State.AuctionState) {
        self.addOperation(.UpdateStarGiftAuctionState(giftId: giftId, state: state))
    }
    
    mutating func updateStarGiftAuctionMyState(giftId: Int64, state: GiftAuctionContext.State.MyState) {
        self.addOperation(.UpdateStarGiftAuctionMyState(giftId: giftId, state: state))
    }
    
    mutating func updateEmojiGameInfo(info: EmojiGameInfo) {
        self.addOperation(.UpdateEmojiGameInfo(info: info))
    }
    
    mutating func addOperation(_ operation: AccountStateMutationOperation) {
        switch operation {
        case .DeleteMessages, .DeleteMessagesWithGlobalIds, .EditMessage, .UpsertEphemeralReplacement, .DeleteEphemeralMessages, .UpdateMessagePoll, .UpdateMessageReactions, .UpdateMedia, .UpdateStoryExtendedMedia, .ReadOutbox, .MergePeerPresences, .UpdateSecretChat, .AddSecretMessages, .ReadSecretOutbox, .AddPeerInputActivity, .AddPeerLiveTypingDraftUpdate, .AddPeerLiveTypingDraftStop, .UpdateCachedPeerData, .UpdatePinnedItemIds, .UpdatePinnedSavedItemIds, .RefreshStoredForumTopics, .EditForumTopic, .UpdatePinnedTopic, .UpdatePinnedTopicOrder, .ReadMessageContents, .UpdateMessageImpressionCount, .UpdateInstalledStickerPacks, .UpdateRecentGifs, .UpdateChatInputState, .UpdateAiComposeChatStyle, .UpdateCall, .AddCallSignalingData, .UpdateLangPack, .UpdateMinAvailableMessage, .UpdatePeerChatUnreadMark, .UpdatePeerChatInclusion, .RaiseChatListMinTimestamp, .RestoreChatListMinTimestamp, .UpdateTheme, .UpdateWallpaper, .SyncChatListFilters, .UpdateChatListFilterOrder, .UpdateChatListFilter, .UpdateReadThread, .UpdateGroupCallParticipants, .UpdateGroupCall, .UpdateGroupCallChainBlocks, .UpdateGroupCallMessage, .UpdateGroupCallOpaqueMessage, .UpdateMessagesPinned, .UpdateAutoremoveTimeout, .UpdateAttachMenuBots, .UpdateAudioTranscription, .UpdateConfig, .UpdateMessageWidgetData, .UpdateExtendedMedia, .ResetForumTopic, .UpdateStory, .UpdateReadStories, .UpdateStoryStealthMode, .UpdateStorySentReaction, .UpdateNewAuthorization, .UpdateNewBotConnection, .UpdateWebBrowserSettings, .UpdateWebBrowserException, .UpdateStarsBalance, .UpdateStarsRevenueStatus, .UpdateStarsReactionsDefaultPrivacy, .ReportMessageDelivery, .UpdateMonoForumNoPaidException, .UpdateReadFeed, .UpdateFeedSettings, .UpdateStarGiftAuctionState, .UpdateStarGiftAuctionMyState, .UpdateEmojiGameInfo, .UpdateWalletState, .UpdateAgentSettings, .UpdateWalletTransfer, .UpdateWalletTonConnectEvent:
                break
            case let .AddMessages(messages, location):
                for message in messages {
                    if case let .Id(id) = message.id {
                        self.storedMessages.insert(id)
                        if location == .UpperHistoryBlock || location == .InOrder {
                            if (id.peerId.namespace == Namespaces.Peer.CloudUser || id.peerId.namespace == Namespaces.Peer.CloudGroup) && id.namespace == Namespaces.Message.Cloud {
                                if let updatedMaxMessageId = self.updatedMaxMessageId {
                                    if updatedMaxMessageId < id.id {
                                        self.updatedMaxMessageId = id.id
                                    }
                                } else {
                                    self.updatedMaxMessageId = id.id
                                }
                            }
                        }
                        inner: for attribute in message.attributes {
                            if let attribute = attribute as? ReplyMessageAttribute {
                                self.referencedReplyMessageIds.add(sourceId: id, targetId: attribute.messageId)
                            }
                        }
                    }
                }
            case let .AddScheduledMessages(messages):
                for message in messages {
                    if case let .Id(id) = message.id {
                        self.storedMessages.insert(id)
                        inner: for attribute in message.attributes {
                            if let attribute = attribute as? ReplyMessageAttribute {
                                self.referencedReplyMessageIds.add(sourceId: id, targetId: attribute.messageId)
                            }
                        }
                    }
                }
            case let .AddQuickReplyMessages(messages):
                for message in messages {
                    if case let .Id(id) = message.id {
                        self.storedMessages.insert(id)
                        inner: for attribute in message.attributes {
                            if let attribute = attribute as? ReplyMessageAttribute {
                                self.referencedReplyMessageIds.add(sourceId: id, targetId: attribute.messageId)
                            }
                        }
                    }
                }
            case let .UpdateState(state):
                self.state = state
            case let .UpdateChannelState(peerId, pts):
                self.channelStates[peerId] = AccountStateChannelState(pts: pts)
            case .UpdateChannelInvalidationPts:
                break
            case .UpdateChannelSynchronizedUntilMessage:
                break
            case let .UpdateNotificationSettings(subject, notificationSettings):
                if case let .peer(peerId, threadId) = subject {
                    if threadId == nil, var currentInfo = self.peerChatInfos[peerId] {
                        currentInfo.notificationSettings = notificationSettings
                        self.peerChatInfos[peerId] = currentInfo
                    }
                }
            case .UpdateGlobalNotificationSettings:
                break
            case let .MergeApiChats(chats):
                for chat in chats {
                    if let groupOrChannel = mergeGroupOrChannel(lhs: peers[chat.peerId], rhs: chat) {
                        peers[groupOrChannel.id] = groupOrChannel
                        insertedPeers[groupOrChannel.id] = groupOrChannel
                    }
                }
            case let .MergeApiUsers(users):
                for apiUser in users {
                    if let user = TelegramUser.merge(peers[apiUser.peerId] as? TelegramUser, rhs: apiUser) {
                        peers[user.id] = user
                        insertedPeers[user.id] = user
                    }
                }
            case let .UpdatePeer(id, f):
                let peer = self.peers[id]
                if let updatedPeer = f(peer) {
                    peers[id] = updatedPeer
                    insertedPeers[id] = updatedPeer
                }
            case let .ReadInbox(messageId):
                let current = self.readInboxMaxIds[messageId.peerId]
                if current == nil || current! < messageId {
                    self.readInboxMaxIds[messageId.peerId] = messageId
                }
            case let .ResetReadState(peerId, namespace, maxIncomingReadId, _, _, _, _):
                let current = self.readInboxMaxIds[peerId]
                if namespace == Namespaces.Message.Cloud {
                    if current == nil || current!.id < maxIncomingReadId {
                        self.readInboxMaxIds[peerId] = MessageId(peerId: peerId, namespace: namespace, id: maxIncomingReadId)
                    }
                }
            case let .ResetIncomingReadState(_, peerId, namespace, maxIncomingReadId, _, _):
                let current = self.readInboxMaxIds[peerId]
                if namespace == Namespaces.Message.Cloud {
                    if current == nil || current!.id < maxIncomingReadId {
                        self.readInboxMaxIds[peerId] = MessageId(peerId: peerId, namespace: namespace, id: maxIncomingReadId)
                    }
                }
            case .ResetMessageCounters, .ForgetMessageCounters, .ForgetChannelMessageCounters:
                break
        }
        
        self.operations.append(operation)
    }
}

struct AccountFinalState {
    var state: AccountMutableState
    var shouldPoll: Bool
    var incomplete: Bool
    var discard: Bool
    /// The channels `finalStateWithChannelRecovery` reset inline (`resetChannels`, one `getPeerDialogs`), with the pts
    /// each was named with. Their resets ride in `state`: a refused replay drops them with it, so `applyDifferenceAnswer`
    /// records them for the next poll (`invalidatedChannels`; old seed 1 of the iterate gate, owner, 2026-11-04:
    /// "Record invalidated (Recommended)").
    var inlineChannelResets: [(peerId: PeerId, pts: Int32?)] = []
    /// The channels whose `updateChannelTooLong`'s carried message `state` stores as the dialog's top, with its index
    /// (`ChannelTooLongTopPolicy.storeCarriedMessage`): the core path's first page counts them as shown, so their resets
    /// wait for its release (layer 238); the replay does not notify those messages, their channels' commits do
    /// (`ReplayPrepass`, `AccountStateManager.Impl.deferredCarriedTopNotifications`).
    var storedChannelTops: [PeerId: MessageIndex] = [:]

    /// What `processBatch` does with a pushed batch's final state. Only that path reads it: the difference paths
    /// and the channel resets replay whatever the flags say (Q10).
    enum FollowUp {
        /// Not replayed: a chat the batch needs local chat state for has no chat info and none could be requested
        /// (`resolveMissingPeerChatInfos`; its peer is not in the batch's state, or is but `apiInputDialogPeer` makes
        /// no input peer for it, G5). A getDifference replaces the batch.
        case discard
        /// Replayed, and its events are queued.
        case apply
        /// Replayed, and its events are queued; the batch had a common pts, qts or seq hole, so a gap wait (`gapWait`)
        /// follows at the end of the queue and ends in a getDifference.
        case applyThenAwaitGap
        /// Replayed, all of its events are queued (Q4: pts moved past them, so the poll does not bring them again), and
        /// a getDifference replaces the queued operations: the batch had a `.reset` group (updatesTooLong or a session
        /// reset), or one of its channel polls failed (CHANNEL_PRIVATE, CHANNEL_INVALID).
        case applyThenPoll
    }
    
    /// `discard` first (the interpreter sets `shouldPoll` with it), then `shouldPoll`, then `incomplete`. A replay that
    /// `replayFinalState` refuses is followed by a getDifference whatever this says.
    var followUp: FollowUp {
        if self.discard {
            return .discard
        } else if self.shouldPoll {
            return .applyThenPoll
        } else if self.incomplete {
            return .applyThenAwaitGap
        } else {
            return .apply
        }
    }
}

struct AccountReplayedFinalState {
    let state: AccountFinalState
    let addedIncomingMessageIds: [MessageId]
    let addedReactionEvents: [(reactionAuthor: Peer, reaction: MessageReaction.Reaction, message: Message, timestamp: Int32)]
    let wasScheduledMessageIds: [MessageId]
    let deletedMessageIds: [DeletedMessageId]
    let updatedTypingActivities: [PeerActivitySpace: [PeerId: PeerInputActivity?]]
    let updatedWebpages: [MediaId: TelegramMediaWebpage?]
    let updatedCalls: [Api.PhoneCall]
    let addedCallSignalingData: [(Int64, Data)]
    let updatedGroupCallParticipants: [(Int64, GroupCallParticipantsContext.Update)]
    let groupCallMessageUpdates: [GroupCallMessageUpdate]
    let storyUpdates: [InternalStoryUpdate]
    let delayNotificatonsUntil: Int32?
    let updatedIncomingThreadReadStates: [PeerAndBoundThreadId: MessageId.Id]
    let updatedOutgoingThreadReadStates: [PeerAndBoundThreadId: MessageId.Id]
    let updateConfig: Bool
    let isPremiumUpdated: Bool
    let updatedStarsBalance: [PeerId: StarsAmount]
    let updatedTonBalance: [PeerId: StarsAmount]
    let walletTransferUpdates: [WalletTransferUpdate]
    let walletTonConnectEvents: [WalletTonConnectEvent]
    let updatedWalletState: Api.WalletState?
    let updatedAgentSettings: EngineAgentSettings?
    let updatedStarsRevenueStatus: [PeerId: StarsRevenueStats.Balances]
    let sentScheduledMessageIds: Set<MessageId>
    let reportMessageDelivery: Set<MessageId>
    let addedConferenceInvitationMessagesIds: [MessageId]
    let updatedStarGiftAuctionState: [Int64: GiftAuctionContext.State.AuctionState]
    let updatedStarGiftAuctionMyState: [Int64: GiftAuctionContext.State.MyState]
    let updatedEmojiGameInfo: EmojiGameInfo?
}

struct AccountFinalStateEvents {
    let addedIncomingMessageIds: [MessageId]
    let addedReactionEvents: [(reactionAuthor: Peer, reaction: MessageReaction.Reaction, message: Message, timestamp: Int32)]
    let wasScheduledMessageIds: [MessageId]
    let deletedMessageIds: [DeletedMessageId]
    let sentScheduledMessageIds: Set<MessageId>
    let updatedTypingActivities: [PeerActivitySpace: [PeerId: PeerInputActivity?]]
    let updatedWebpages: [MediaId: TelegramMediaWebpage?]
    let updatedCalls: [Api.PhoneCall]
    let addedCallSignalingData: [(Int64, Data)]
    let updatedGroupCallParticipants: [(Int64, GroupCallParticipantsContext.Update)]
    let groupCallMessageUpdates: [GroupCallMessageUpdate]
    let storyUpdates: [InternalStoryUpdate]
    let displayAlerts: [(text: String, isDropAuth: Bool)]
    let dismissBotWebViews: [Int64]
    let joinChatWebViewDecisions: [JoinChatWebViewDecision]
    // Read only by `isEmpty`, which decides whether a dispatchEvents operation is queued: do not delete without
    // replacing that term.
    let delayNotificatonsUntil: Int32?
    // Read only by `isEmpty` (see `delayNotificatonsUntil`).
    let updatedMaxMessageId: Int32?
    let updatedQts: Int32?
    let externallyUpdatedPeerId: Set<PeerId>
    let authorizationListUpdated: Bool
    let updatedIncomingThreadReadStates: [PeerAndBoundThreadId: MessageId.Id]
    let updatedOutgoingThreadReadStates: [PeerAndBoundThreadId: MessageId.Id]
    let updateConfig: Bool
    let isPremiumUpdated: Bool
    let updatedStarsBalance: [PeerId: StarsAmount]
    let updatedTonBalance: [PeerId: StarsAmount]
    let walletTransferUpdates: [WalletTransferUpdate]
    let walletTonConnectEvents: [WalletTonConnectEvent]
    let updatedWalletState: Api.WalletState?
    let updatedAgentSettings: EngineAgentSettings?
    let updatedStarsRevenueStatus: [PeerId: StarsRevenueStats.Balances]
    let reportMessageDelivery: Set<MessageId>
    let addedConferenceInvitationMessagesIds: [MessageId]
    let updatedStarGiftAuctionState: [Int64: GiftAuctionContext.State.AuctionState]
    let updatedStarGiftAuctionMyState: [Int64: GiftAuctionContext.State.MyState]
    let updatedEmojiGameInfo: EmojiGameInfo?
    
    var isEmpty: Bool {
        return self.addedIncomingMessageIds.isEmpty && self.addedReactionEvents.isEmpty && self.wasScheduledMessageIds.isEmpty && self.deletedMessageIds.isEmpty && self.sentScheduledMessageIds.isEmpty && self.updatedTypingActivities.isEmpty && self.updatedWebpages.isEmpty && self.updatedCalls.isEmpty && self.addedCallSignalingData.isEmpty && self.updatedGroupCallParticipants.isEmpty && self.groupCallMessageUpdates.isEmpty && self.storyUpdates.isEmpty && self.displayAlerts.isEmpty && self.dismissBotWebViews.isEmpty && self.joinChatWebViewDecisions.isEmpty && self.delayNotificatonsUntil == nil && self.updatedMaxMessageId == nil && self.updatedQts == nil && self.externallyUpdatedPeerId.isEmpty && !authorizationListUpdated && self.updatedIncomingThreadReadStates.isEmpty && self.updatedOutgoingThreadReadStates.isEmpty && !self.updateConfig && !self.isPremiumUpdated && self.updatedStarsBalance.isEmpty && self.updatedTonBalance.isEmpty && self.walletTransferUpdates.isEmpty && self.walletTonConnectEvents.isEmpty && self.updatedWalletState == nil && self.updatedAgentSettings == nil && self.updatedStarsRevenueStatus.isEmpty && self.reportMessageDelivery.isEmpty && self.addedConferenceInvitationMessagesIds.isEmpty && self.updatedStarGiftAuctionState.isEmpty && self.updatedStarGiftAuctionMyState.isEmpty && self.updatedEmojiGameInfo == nil
    }
    
    /// No events. Every field is given here, as at every other construction (seam 7). The compiler holds
    /// that only for a field added by the convention: a stored `let` with no initial value, which the
    /// memberwise init below sets from a parameter with no default. Such a field does not compile until
    /// `init(state:)` assigns it and `init()`, `init(addedIncomingMessageIds:)`, `union(with:)` and the test target's
    /// `AccountFinalStateEvents.testing(...)` pass it. A `var` with an initial value, an optional `var`
    /// or a parameter given a default still compiles, and `union(with:)` would drop that field at every
    /// merge; `AccountFinalStateEventsUnionTests.testStoredFieldCountMatchesEveryInitAndUnion` counts the
    /// stored fields, so it fails for a new field of any kind. Tests that name only some fields use
    /// `AccountFinalStateEvents.testing(...)`.
    init() {
        self.init(addedIncomingMessageIds: [], addedReactionEvents: [], wasScheduledMessageIds: [], deletedMessageIds: [], updatedTypingActivities: [:], updatedWebpages: [:], updatedCalls: [], addedCallSignalingData: [], updatedGroupCallParticipants: [], groupCallMessageUpdates: [], storyUpdates: [], displayAlerts: [], dismissBotWebViews: [], joinChatWebViewDecisions: [], delayNotificatonsUntil: nil, updatedMaxMessageId: nil, updatedQts: nil, externallyUpdatedPeerId: Set(), authorizationListUpdated: false, updatedIncomingThreadReadStates: [:], updatedOutgoingThreadReadStates: [:], updateConfig: false, isPremiumUpdated: false, updatedStarsBalance: [:], updatedTonBalance: [:], walletTransferUpdates: [], walletTonConnectEvents: [], updatedWalletState: nil, updatedAgentSettings: nil, updatedStarsRevenueStatus: [:], sentScheduledMessageIds: Set(), reportMessageDelivery: Set(), addedConferenceInvitationMessagesIds: [], updatedStarGiftAuctionState: [:], updatedStarGiftAuctionMyState: [:], updatedEmojiGameInfo: nil)
    }

    /// Events that only add `ids` to the incoming messages to notify, for `union(with:)` onto others.
    init(addedIncomingMessageIds ids: [MessageId]) {
        self.init(addedIncomingMessageIds: ids, addedReactionEvents: [], wasScheduledMessageIds: [], deletedMessageIds: [], updatedTypingActivities: [:], updatedWebpages: [:], updatedCalls: [], addedCallSignalingData: [], updatedGroupCallParticipants: [], groupCallMessageUpdates: [], storyUpdates: [], displayAlerts: [], dismissBotWebViews: [], joinChatWebViewDecisions: [], delayNotificatonsUntil: nil, updatedMaxMessageId: nil, updatedQts: nil, externallyUpdatedPeerId: Set(), authorizationListUpdated: false, updatedIncomingThreadReadStates: [:], updatedOutgoingThreadReadStates: [:], updateConfig: false, isPremiumUpdated: false, updatedStarsBalance: [:], updatedTonBalance: [:], walletTransferUpdates: [], walletTonConnectEvents: [], updatedWalletState: nil, updatedAgentSettings: nil, updatedStarsRevenueStatus: [:], sentScheduledMessageIds: Set(), reportMessageDelivery: Set(), addedConferenceInvitationMessagesIds: [], updatedStarGiftAuctionState: [:], updatedStarGiftAuctionMyState: [:], updatedEmojiGameInfo: nil)
    }
    
    init(addedIncomingMessageIds: [MessageId], addedReactionEvents: [(reactionAuthor: Peer, reaction: MessageReaction.Reaction, message: Message, timestamp: Int32)], wasScheduledMessageIds: [MessageId], deletedMessageIds: [DeletedMessageId], updatedTypingActivities: [PeerActivitySpace: [PeerId: PeerInputActivity?]], updatedWebpages: [MediaId: TelegramMediaWebpage?], updatedCalls: [Api.PhoneCall], addedCallSignalingData: [(Int64, Data)], updatedGroupCallParticipants: [(Int64, GroupCallParticipantsContext.Update)], groupCallMessageUpdates: [GroupCallMessageUpdate], storyUpdates: [InternalStoryUpdate], displayAlerts: [(text: String, isDropAuth: Bool)], dismissBotWebViews: [Int64], joinChatWebViewDecisions: [JoinChatWebViewDecision], delayNotificatonsUntil: Int32?, updatedMaxMessageId: Int32?, updatedQts: Int32?, externallyUpdatedPeerId: Set<PeerId>, authorizationListUpdated: Bool, updatedIncomingThreadReadStates: [PeerAndBoundThreadId: MessageId.Id], updatedOutgoingThreadReadStates: [PeerAndBoundThreadId: MessageId.Id], updateConfig: Bool, isPremiumUpdated: Bool, updatedStarsBalance: [PeerId: StarsAmount], updatedTonBalance: [PeerId: StarsAmount], walletTransferUpdates: [WalletTransferUpdate], walletTonConnectEvents: [WalletTonConnectEvent], updatedWalletState: Api.WalletState?, updatedAgentSettings: EngineAgentSettings?, updatedStarsRevenueStatus: [PeerId: StarsRevenueStats.Balances], sentScheduledMessageIds: Set<MessageId>, reportMessageDelivery: Set<MessageId>, addedConferenceInvitationMessagesIds: [MessageId], updatedStarGiftAuctionState: [Int64: GiftAuctionContext.State.AuctionState], updatedStarGiftAuctionMyState: [Int64: GiftAuctionContext.State.MyState], updatedEmojiGameInfo: EmojiGameInfo?) {
        self.addedIncomingMessageIds = addedIncomingMessageIds
        self.addedReactionEvents = addedReactionEvents
        self.wasScheduledMessageIds = wasScheduledMessageIds
        self.deletedMessageIds = deletedMessageIds
        self.updatedTypingActivities = updatedTypingActivities
        self.updatedWebpages = updatedWebpages
        self.updatedCalls = updatedCalls
        self.addedCallSignalingData = addedCallSignalingData
        self.updatedGroupCallParticipants = updatedGroupCallParticipants
        self.groupCallMessageUpdates = groupCallMessageUpdates
        self.storyUpdates = storyUpdates
        self.displayAlerts = displayAlerts
        self.dismissBotWebViews = dismissBotWebViews
        self.joinChatWebViewDecisions = joinChatWebViewDecisions
        self.delayNotificatonsUntil = delayNotificatonsUntil
        self.updatedMaxMessageId = updatedMaxMessageId
        self.updatedQts = updatedQts
        self.externallyUpdatedPeerId = externallyUpdatedPeerId
        self.authorizationListUpdated = authorizationListUpdated
        self.updatedIncomingThreadReadStates = updatedIncomingThreadReadStates
        self.updatedOutgoingThreadReadStates = updatedOutgoingThreadReadStates
        self.updateConfig = updateConfig
        self.isPremiumUpdated = isPremiumUpdated
        self.updatedStarsBalance = updatedStarsBalance
        self.updatedTonBalance = updatedTonBalance
        self.walletTransferUpdates = walletTransferUpdates
        self.walletTonConnectEvents = walletTonConnectEvents
        self.updatedWalletState = updatedWalletState
        self.updatedAgentSettings = updatedAgentSettings
        self.updatedStarsRevenueStatus = updatedStarsRevenueStatus
        self.sentScheduledMessageIds = sentScheduledMessageIds
        self.reportMessageDelivery = reportMessageDelivery
        self.addedConferenceInvitationMessagesIds = addedConferenceInvitationMessagesIds
        self.updatedStarGiftAuctionState = updatedStarGiftAuctionState
        self.updatedStarGiftAuctionMyState = updatedStarGiftAuctionMyState
        self.updatedEmojiGameInfo = updatedEmojiGameInfo
    }
    
    init(state: AccountReplayedFinalState) {
        self.addedIncomingMessageIds = state.addedIncomingMessageIds
        self.addedReactionEvents = state.addedReactionEvents
        self.wasScheduledMessageIds = state.wasScheduledMessageIds
        self.deletedMessageIds = state.deletedMessageIds
        self.updatedTypingActivities = state.updatedTypingActivities
        self.updatedWebpages = state.updatedWebpages
        self.updatedCalls = state.updatedCalls
        self.addedCallSignalingData = state.addedCallSignalingData
        self.updatedGroupCallParticipants = state.updatedGroupCallParticipants
        self.groupCallMessageUpdates = state.groupCallMessageUpdates
        self.storyUpdates = state.storyUpdates
        self.displayAlerts = state.state.state.displayAlerts
        self.dismissBotWebViews = state.state.state.dismissBotWebViews
        self.joinChatWebViewDecisions = state.state.state.joinChatWebViewDecisions
        self.delayNotificatonsUntil = state.delayNotificatonsUntil
        self.updatedMaxMessageId = state.state.state.updatedMaxMessageId
        self.updatedQts = state.state.state.updatedQts
        self.externallyUpdatedPeerId = state.state.state.externallyUpdatedPeerId
        self.authorizationListUpdated = state.state.state.authorizationListUpdated
        self.updatedIncomingThreadReadStates = state.updatedIncomingThreadReadStates
        self.updatedOutgoingThreadReadStates = state.updatedOutgoingThreadReadStates
        self.updateConfig = state.updateConfig
        self.isPremiumUpdated = state.isPremiumUpdated
        self.updatedStarsBalance = state.updatedStarsBalance
        self.updatedTonBalance = state.updatedTonBalance
        self.walletTransferUpdates = state.walletTransferUpdates
        self.walletTonConnectEvents = state.walletTonConnectEvents
        self.updatedWalletState = state.updatedWalletState
        self.updatedAgentSettings = state.updatedAgentSettings
        self.updatedStarsRevenueStatus = state.updatedStarsRevenueStatus
        self.sentScheduledMessageIds = state.sentScheduledMessageIds
        self.reportMessageDelivery = state.reportMessageDelivery
        self.addedConferenceInvitationMessagesIds = state.addedConferenceInvitationMessagesIds
        self.updatedStarGiftAuctionState = state.updatedStarGiftAuctionState
        self.updatedStarGiftAuctionMyState = state.updatedStarGiftAuctionMyState
        self.updatedEmojiGameInfo = state.updatedEmojiGameInfo
    }
    
    /// These events followed by `other`, the events of a LATER replay: every caller unions in replay
    /// order (difference slices in turn, then the channel resets replayed after the difference). Lists
    /// append and sets unite; a value that describes current state (a balance, revenue status, auction
    /// state, wallet state, emoji game info, web page, or a peer's typing activity in a chat) takes the
    /// later one; read maxima, the max message id, qts and the notification delay take the maximum.
    func union(with other: AccountFinalStateEvents) -> AccountFinalStateEvents {
        var delayNotificatonsUntil = self.delayNotificatonsUntil
        if let otherDelayNotificatonsUntil = other.delayNotificatonsUntil {
            if delayNotificatonsUntil == nil || otherDelayNotificatonsUntil > delayNotificatonsUntil! {
                delayNotificatonsUntil = otherDelayNotificatonsUntil
            }
        }
        var updatedMaxMessageId: Int32?
        var updatedQts: Int32?
        if let lhsMaxMessageId = self.updatedMaxMessageId, let rhsMaxMessageId = other.updatedMaxMessageId {
            updatedMaxMessageId = max(lhsMaxMessageId, rhsMaxMessageId)
        } else {
            updatedMaxMessageId = self.updatedMaxMessageId ?? other.updatedMaxMessageId
        }
        if let lhsQts = self.updatedQts, let rhsQts = other.updatedQts {
            updatedQts = max(lhsQts, rhsQts)
        } else {
            updatedQts = self.updatedQts ?? other.updatedQts
        }
        
        let externallyUpdatedPeerId = self.externallyUpdatedPeerId.union(other.externallyUpdatedPeerId)
        let authorizationListUpdated = self.authorizationListUpdated || other.authorizationListUpdated
        
        let updateConfig = self.updateConfig || other.updateConfig
        
        let isPremiumUpdated = self.isPremiumUpdated || other.isPremiumUpdated
        
        var sentScheduledMessageIds = self.sentScheduledMessageIds
        sentScheduledMessageIds.formUnion(other.sentScheduledMessageIds)
        
        var reportMessageDelivery = self.reportMessageDelivery
        reportMessageDelivery.formUnion(other.reportMessageDelivery)

        var addedConferenceInvitationMessagesIds = self.addedConferenceInvitationMessagesIds
        addedConferenceInvitationMessagesIds.append(contentsOf: other.addedConferenceInvitationMessagesIds)
        
        return AccountFinalStateEvents(
            addedIncomingMessageIds: self.addedIncomingMessageIds + other.addedIncomingMessageIds,
            addedReactionEvents: self.addedReactionEvents + other.addedReactionEvents,
            wasScheduledMessageIds: self.wasScheduledMessageIds + other.wasScheduledMessageIds,
            deletedMessageIds: self.deletedMessageIds + other.deletedMessageIds,
            // Per chat, then per peer. `merging` keeps a nil activity (stop typing), which a subscript
            // assignment would drop.
            updatedTypingActivities: self.updatedTypingActivities.merging(other.updatedTypingActivities, uniquingKeysWith: { earlier, later in
                return earlier.merging(later, uniquingKeysWith: { _, laterActivity in laterActivity })
            }),
            updatedWebpages: self.updatedWebpages.merging(other.updatedWebpages, uniquingKeysWith: { _, later in later }),
            updatedCalls: self.updatedCalls + other.updatedCalls,
            addedCallSignalingData: self.addedCallSignalingData + other.addedCallSignalingData,
            updatedGroupCallParticipants: self.updatedGroupCallParticipants + other.updatedGroupCallParticipants,
            groupCallMessageUpdates: self.groupCallMessageUpdates + other.groupCallMessageUpdates,
            storyUpdates: self.storyUpdates + other.storyUpdates,
            displayAlerts: self.displayAlerts + other.displayAlerts,
            dismissBotWebViews: self.dismissBotWebViews + other.dismissBotWebViews,
            joinChatWebViewDecisions: self.joinChatWebViewDecisions + other.joinChatWebViewDecisions,
            delayNotificatonsUntil: delayNotificatonsUntil,
            updatedMaxMessageId: updatedMaxMessageId,
            updatedQts: updatedQts,
            externallyUpdatedPeerId: externallyUpdatedPeerId,
            authorizationListUpdated: authorizationListUpdated,
            updatedIncomingThreadReadStates: self.updatedIncomingThreadReadStates.merging(other.updatedIncomingThreadReadStates, uniquingKeysWith: { lhs, rhs in max(lhs, rhs) }),
            updatedOutgoingThreadReadStates: self.updatedOutgoingThreadReadStates.merging(other.updatedOutgoingThreadReadStates, uniquingKeysWith: { lhs, rhs in max(lhs, rhs) }),
            updateConfig: updateConfig,
            isPremiumUpdated: isPremiumUpdated,
            updatedStarsBalance: self.updatedStarsBalance.merging(other.updatedStarsBalance, uniquingKeysWith: { _, later in later }),
            updatedTonBalance: self.updatedTonBalance.merging(other.updatedTonBalance, uniquingKeysWith: { _, later in later }),
            walletTransferUpdates: self.walletTransferUpdates + other.walletTransferUpdates,
            walletTonConnectEvents: self.walletTonConnectEvents + other.walletTonConnectEvents,
            updatedWalletState: other.updatedWalletState ?? self.updatedWalletState,
            updatedAgentSettings: other.updatedAgentSettings ?? self.updatedAgentSettings,
            updatedStarsRevenueStatus: self.updatedStarsRevenueStatus.merging(other.updatedStarsRevenueStatus, uniquingKeysWith: { _, later in later }),
            sentScheduledMessageIds: sentScheduledMessageIds,
            reportMessageDelivery: reportMessageDelivery,
            addedConferenceInvitationMessagesIds: addedConferenceInvitationMessagesIds,
            updatedStarGiftAuctionState: self.updatedStarGiftAuctionState.merging(other.updatedStarGiftAuctionState, uniquingKeysWith: { _, later in later }),
            updatedStarGiftAuctionMyState: self.updatedStarGiftAuctionMyState.merging(other.updatedStarGiftAuctionMyState, uniquingKeysWith: { _, later in later }),
            updatedEmojiGameInfo: other.updatedEmojiGameInfo ?? self.updatedEmojiGameInfo
        )
    }
}
