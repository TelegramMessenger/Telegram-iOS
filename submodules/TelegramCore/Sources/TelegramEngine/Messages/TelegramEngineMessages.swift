import Foundation
import NetworkPrimitives
import SwiftSignalKit
import Postbox
internal import TelegramApi

public enum EngineMessageRemovalRefusal: Equatable {
    case deleteMessages(ids: [EngineMessage.Id])
    case clearHistory(peerId: EnginePeer.Id, topMessageId: EngineMessage.Id?, minTimestamp: Int32?, maxTimestamp: Int32?)
    case leaveGroup(peerId: EnginePeer.Id, topMessageId: EngineMessage.Id?)
    case deleteGroup(peerId: EnginePeer.Id, topMessageId: EngineMessage.Id?)
}

public enum EngineOutgoingMessageContent {
    case text(String, [MessageTextEntity])
    case file(FileMediaReference)
    case contextResult(ChatContextResultCollection, ChatContextResult)
    case preparedInlineMessage(PreparedInlineMessage)
}

public final class StoryPreloadInfo {
    public enum Priority: Comparable {
        case top(position: Int)
        case next(position: Int)
    }
    
    public let peer: PeerReference
    public let storyId: Int32
    public let media: EngineMedia
    public let reactions: [MessageReaction.Reaction]
    public let priority: Priority
    
    public init(
        peer: PeerReference,
        storyId: Int32,
        media: EngineMedia,
        reactions: [MessageReaction.Reaction],
        priority: Priority
    ) {
        self.peer = peer
        self.storyId = storyId
        self.media = media
        self.reactions = reactions
        self.priority = priority
    }
}

public final class TelegramGlobalPostSearchState: Codable, Equatable {
    public let totalFreeSearches: Int32
    public let remainingFreeSearches: Int32
    public let price: StarsAmount
    public let unlockTimestamp: Int32?
    
    public init(totalFreeSearches: Int32, remainingFreeSearches: Int32, price: StarsAmount, unlockTimestamp: Int32?) {
        self.totalFreeSearches = totalFreeSearches
        self.remainingFreeSearches = remainingFreeSearches
        self.price = price
        self.unlockTimestamp = unlockTimestamp
    }
    
    public static func ==(lhs: TelegramGlobalPostSearchState, rhs: TelegramGlobalPostSearchState) -> Bool {
        if lhs.totalFreeSearches != rhs.totalFreeSearches {
            return false
        }
        if lhs.remainingFreeSearches != rhs.remainingFreeSearches {
            return false
        }
        if lhs.price != rhs.price {
            return false
        }
        if lhs.unlockTimestamp != rhs.unlockTimestamp {
            return false
        }
        return true
    }
}

public struct TelegramMessageReadMetric {
    public let id: Int64
    public let messageId: EngineMessage.Id
    public let timeInViewMs: Int
    public let activeTimeInViewMs: Int
    public let heightToViewportRatio: Double
    public let seenRangeRatio: Double
    public let attribution: EngineFeedAttribution?
    public let surface: EngineFeedSurface?
    /// The phase's end by the device clock; `reportPeerReadMetrics` sends it in server time.
    public var eventTime: Int32?
    
    public init(id: Int64, messageId: EngineMessage.Id, timeInViewMs: Int, activeTimeInViewMs: Int, heightToViewportRatio: Double, seenRangeRatio: Double, attribution: EngineFeedAttribution? = nil, surface: EngineFeedSurface? = nil, eventTime: Int32? = Int32(clamping: Int64(Date().timeIntervalSince1970))) {
        self.id = id
        self.messageId = messageId
        self.timeInViewMs = timeInViewMs
        self.activeTimeInViewMs = activeTimeInViewMs
        self.heightToViewportRatio = heightToViewportRatio
        self.seenRangeRatio = seenRangeRatio
        self.attribution = attribution
        self.surface = surface
        self.eventTime = eventTime
    }
}

/// The most reads one `messages.reportReadMetrics` call carries.
let readMetricsPerCall = 100

func requestPeerReadMetrics(
    peer: Api.InputPeer,
    metrics: [TelegramMessageReadMetric],
    request: (NewsRPC<Api.Bool>) -> Signal<Api.Bool, MTRpcError>
) -> Signal<Never, NoError> {
    return request(Api.functions.messages.reportReadMetrics(
        peer: peer,
        metrics: metrics.map { metric in
            #if TELEGRAM_NEWS_FEED_API
            let recommendation = metric.attribution?.recommendation
            var flags: Int32 = 0
            // No slate: neither id nor rank (reads.md §5; rank 0 goes only with an id).
            if recommendation?.id != nil { flags |= (1 << 0) | (1 << 1) }
            if metric.surface != nil { flags |= 1 << 3 }
            if metric.attribution != nil { flags |= 1 << 2 }
            if metric.eventTime != nil { flags |= 1 << 4 }
            return Api.InputMessageReadMetric.inputMessageReadMetric(Api.InputMessageReadMetric.Cons_inputMessageReadMetric(
                msgId: metric.messageId.id,
                viewId: metric.id,
                timeInViewMs: Int32(clamping: metric.timeInViewMs),
                activeTimeInViewMs: Int32(clamping: metric.activeTimeInViewMs),
                heightToViewportRatioPermille: Int32((metric.heightToViewportRatio * 1000.0).rounded()),
                seenRangeRatioPermille: Int32((metric.seenRangeRatio * 1000.0).rounded()),
                flags: flags,
                recommendationId: recommendation?.id,
                recommendationRank: recommendation?.id == nil ? nil : recommendation?.rank,
                recommendationRole: metric.attribution?.role.rawValue,
                surface: metric.surface?.rawValue,
                eventTime: metric.eventTime
            ))
            #else
            // The feed is parked: no recommendation, surface or event time (the schema has none).
            return Api.InputMessageReadMetric.inputMessageReadMetric(Api.InputMessageReadMetric.Cons_inputMessageReadMetric(
                msgId: metric.messageId.id,
                viewId: metric.id,
                timeInViewMs: Int32(metric.timeInViewMs),
                activeTimeInViewMs: Int32(metric.activeTimeInViewMs),
                heightToViewportRatioPermille: Int32((metric.heightToViewportRatio * 1000.0).rounded()),
                seenRangeRatioPermille: Int32((metric.seenRangeRatio * 1000.0).rounded())
            ))
            #endif
        }
    ))
    |> `catch` { error -> Signal<Api.Bool, NoError> in
        Logger.shared.log("ReadMetrics", "sent messages.reportReadMetrics \(metrics.count) → \(error.errorDescription ?? "error")")
        return .complete()
    }
    |> mapToSignal { result -> Signal<Never, NoError> in
        if case .boolTrue = result {
            Logger.shared.log("ReadMetrics", "sent messages.reportReadMetrics \(metrics.count) → ok")
        } else {
            Logger.shared.log("ReadMetrics", "sent messages.reportReadMetrics \(metrics.count) → false")
        }
        return .complete()
    }
}

extension TelegramMessageReadMetric {
    /// The capture line (reads-tests §1): `<peer>:<post> <in>/<active>ms <h>/<seen>‰ <surface> <S>#<r> <role>
    /// @<event_time>`; no slate `-#0`, no role `-`.
    var logDescription: String {
        let recommendation = self.attribution?.recommendation
        let slate = recommendation?.id.map { "\($0)#\(recommendation?.rank ?? 0)" } ?? "-#0"
        return "\(self.messageId.peerId.id._internalGetInt64Value()):\(self.messageId.id) \(self.timeInViewMs)/\(self.activeTimeInViewMs)ms \(Int((self.heightToViewportRatio * 1000.0).rounded()))/\(Int((self.seenRangeRatio * 1000.0).rounded()))‰ \(self.surface?.rawValue ?? "-") \(slate) \(self.attribution?.role.rawValue ?? "-") @\(self.eventTime.map { "\($0)" } ?? "-")"
    }
}

final class StoryViewRefreshContext {
    struct Request {
        let id: UUID
        let storyIds: [StoryId]
    }

    private let pending = Atomic<[StoryId: [UUID]]>(value: [:])

    func begin(peerId: PeerId, ids: [Int32]) -> Request {
        let request = Request(id: UUID(), storyIds: ids.map { StoryId(peerId: peerId, id: $0) })
        _ = self.pending.modify { pending in
            var pending = pending
            for id in request.storyIds { pending[id, default: []].append(request.id) }
            return pending
        }
        return request
    }

    func contains(peerId: PeerId, id: Int32, request: Request) -> Bool {
        return self.pending.with { $0[StoryId(peerId: peerId, id: id)]?.contains(request.id) == true }
    }

    func take(_ ids: Set<Int32>, for request: Request) -> Set<Int32> {
        var accepted = Set<Int32>()
        _ = self.pending.modify { pending in
            var pending = pending
            for id in request.storyIds where ids.contains(id.id) {
                guard var requests = pending[id], let index = requests.firstIndex(of: request.id) else { continue }
                accepted.insert(id.id)
                requests.removeSubrange(...index)
                if requests.isEmpty { pending.removeValue(forKey: id) } else { pending[id] = requests }
            }
            return pending
        }
        return accepted
    }

    func take(_ views: [Int32: Stories.Item.Views], for request: Request) -> [Int32: Stories.Item.Views] {
        let accepted = self.take(Set(views.keys), for: request)
        return views.filter { accepted.contains($0.key) }
    }

    func invalidate(peerId: PeerId, ids: [Int32]) {
        _ = self.pending.modify { pending in
            var pending = pending
            for id in ids { pending.removeValue(forKey: StoryId(peerId: peerId, id: id)) }
            return pending
        }
    }

    func finish(_ request: Request) {
        _ = self.pending.modify { pending in
            var pending = pending
            for id in request.storyIds {
                guard var requests = pending[id], let index = requests.firstIndex(of: request.id) else { continue }
                requests.remove(at: index)
                if requests.isEmpty { pending.removeValue(forKey: id) } else { pending[id] = requests }
            }
            return pending
        }
    }
}

public extension TelegramEngine {
    final class Messages {
        // Module-internal rather than private: the MediaPreupload facade lives in its own file and
        // needs the account's network/postbox/preupload manager.
        let account: Account

        init(account: Account) {
            self.account = account
        }

        public func clearCloudDraftsInteractively() -> Signal<Void, NoError> {
            return _internal_clearCloudDraftsInteractively(postbox: self.account.postbox, network: self.account.network, accountPeerId: self.account.peerId, retryFetch: true)
            |> mapToSignal { _ -> Signal<Void, NoError> in .complete() }
        }

        public func clearCloudDraftsInteractivelyWithResult() -> Signal<Bool, NoError> {
            return _internal_clearCloudDraftsInteractively(postbox: self.account.postbox, network: self.account.network, accountPeerId: self.account.peerId, retryFetch: false)
        }

        public func stopIncomingTypingDraft(peerId: EnginePeer.Id, threadId: Int64?) -> Signal<Never, NoError> {
            return _internal_stopIncomingTypingDraft(postbox: self.account.postbox, network: self.account.network, peerId: peerId, threadId: threadId)
        }

        public func applyMaxReadIndexInteractively(index: MessageIndex) -> Signal<Void, NoError> {
            return _internal_applyMaxReadIndexInteractively(postbox: self.account.postbox, stateManager: self.account.stateManager, index: index)
        }

        /// For callers holding only a message id, such as a notification action or a Siri
        /// intent. Prefer `applyMaxReadIndexInteractively(index:)` wherever a real
        /// `MessageIndex` is at hand: a made-up index is wrong for an index-based read
        /// state, which is what a secret chat has. Reports whether a read was applied; it
        /// is not for a secret chat, where reading is destructive and irreversible.
        public func applyMaxReadMessageIdInteractively(messageId: MessageId) -> Signal<Bool, NoError> {
            return _internal_applyMaxReadMessageIdInteractively(postbox: self.account.postbox, stateManager: self.account.stateManager, messageId: messageId)
        }

        public func sendScheduledMessageNowInteractively(messageId: MessageId) -> Signal<Never, NoError> {
            return _internal_sendScheduledMessageNowInteractively(postbox: self.account.postbox, messageId: messageId)
        }

        public func requestMessageActionCallbackPasswordCheck(messageId: MessageId, isGame: Bool, data: MemoryBuffer?) -> Signal<Never, MessageActionCallbackError> {
            return _internal_requestMessageActionCallbackPasswordCheck(account: self.account, messageId: messageId, isGame: isGame, data: data)
        }

        public func requestMessageActionCallback(messageId: MessageId, isGame: Bool, password: String?, data: MemoryBuffer?) -> Signal<MessageActionCallbackResult, MessageActionCallbackError> {
            return _internal_requestMessageActionCallback(account: self.account, messageId: messageId, isGame: isGame, password: password, data: data)
        }

        public func requestMessageActionUrlAuth(subject: MessageActionUrlSubject) -> Signal<MessageActionUrlAuthResult, NoError> {
            return _internal_requestMessageActionUrlAuth(account: self.account, subject: subject)
        }

        public func acceptMessageActionUrlAuth(subject: MessageActionUrlSubject, allowWriteAccess: Bool, sharePhoneNumber: Bool, matchCode: String? = nil) -> Signal<MessageActionUrlAuthResult, MessageActionUrlAuthError> {
            return _internal_acceptMessageActionUrlAuth(account: self.account, subject: subject, allowWriteAccess: allowWriteAccess, sharePhoneNumber: sharePhoneNumber, matchCode: matchCode)
        }
        
        public func declineUrlAuth(url: String) -> Signal<Never, NoError> {
            return _internal_declineUrlAuth(account: self.account, url: url)
        }
        
        public func checkUrlAuthMatchCode(url: String, matchCode: String) -> Signal<Bool, NoError> {
            return _internal_checkUrlAuthMatchCode(account: self.account, url: url, matchCode: matchCode)
        }

        public func searchMessages(location: SearchMessagesLocation, query: String, state: SearchMessagesState?, centerId: MessageId? = nil, limit: Int32 = 100) -> Signal<(SearchMessagesResult, SearchMessagesState), NoError> {
            return _internal_searchMessages(account: self.account, location: location, query: query, state: state, centerId: centerId, limit: limit)
        }
        
        public func getSearchMessageCount(location: SearchMessagesLocation, query: String) -> Signal<Int?, NoError> {
            return _internal_getSearchMessageCount(account: self.account, location: location, query: query)
        }
        
        public func searchHashtagPosts(hashtag: String, state: SearchMessagesState?, limit: Int32 = 100) -> Signal<(SearchMessagesResult, SearchMessagesState), NoError> {
            return _internal_searchHashtagPosts(account: self.account, hashtag: hashtag, state: state, limit: limit)
        }

        public func downloadMessage(messageId: EngineMessage.Id) -> Signal<EngineMessage?, NoError> {
            return _internal_downloadMessage(accountPeerId: self.account.peerId, postbox: self.account.postbox, network: self.account.network, messageId: messageId)
            |> map { message -> EngineMessage? in
                return message.flatMap(EngineMessage.init)
            }
        }

        public func searchMessageIdByTimestamp(peerId: PeerId, threadId: Int64?, timestamp: Int32) -> Signal<MessageId?, NoError> {
            return _internal_searchMessageIdByTimestamp(account: self.account, peerId: peerId, threadId: threadId, timestamp: timestamp)
        }

        public func deleteMessages(transaction: Transaction, ids: [MessageId]) {
            return _internal_deleteMessages(transaction: transaction, mediaBox: self.account.postbox.mediaBox, ids: ids, deleteMedia: true, manualAddMessageThreadStatsDifference: nil)
        }

        /// The resources of every outgoing message not sent yet (pending or failed, in all chats): a resend reads a
        /// local resource from its source again, so a cleanup of local files keeps these.
        public func unsentAndFailedMessageResources() -> Signal<[EngineMediaResource], NoError> {
            return self.account.postbox.transaction { transaction -> [EngineMediaResource] in
                var result: [EngineMediaResource] = []
                for id in transaction.getAllUnsentAndFailedMessageIds() {
                    guard let message = transaction.getMessage(id) else {
                        continue
                    }
                    result.append(contentsOf: outgoingMessageMediaResources(media: message.media, attributes: message.attributes).map { EngineMediaResource($0) })
                }
                return result
            }
        }

        public func deleteAllMessagesWithAuthor(peerId: PeerId, authorId: PeerId, namespace: MessageId.Namespace) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                _internal_deleteAllMessagesWithAuthor(transaction: transaction, mediaBox: self.account.postbox.mediaBox, peerId: peerId, authorId: authorId, namespace: namespace)
            }
            |> ignoreValues
        }

        public func deleteAllMessagesWithForwardAuthor(peerId: EnginePeer.Id, forwardAuthorId: EnginePeer.Id, namespace: MessageId.Namespace) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                _internal_deleteAllMessagesWithForwardAuthor(transaction: transaction, mediaBox: self.account.postbox.mediaBox, peerId: peerId, forwardAuthorId: forwardAuthorId, namespace: namespace)
            }
            |> ignoreValues
        }
        
        public func deleteAllReactionsWithAuthor(peerId: EnginePeer.Id, authorId: EnginePeer.Id, aroundMessageId: EngineMessage.Id? = nil) -> Signal<Never, NoError> {
            return _internal_deleteAllReactionsWithAuthor(account: self.account, peerId: peerId, authorId: authorId, aroundMessageId: aroundMessageId)
        }
        
        public func deleteReaction(messageId: EngineMessage.Id, authorId: EnginePeer.Id) -> Signal<Never, NoError> {
            return _internal_deleteReaction(account: self.account, messageId: messageId, authorId: authorId)
        }

        public func clearCallHistory(forEveryone: Bool) -> Signal<Never, ClearCallHistoryError> {
            return _internal_clearCallHistory(account: self.account, forEveryone: forEveryone)
        }

        public func messageRemovalRefusals() -> Signal<EngineMessageRemovalRefusal, NoError> {
            return self.account.stateManager.messagesRemovedContext.refusals.signal()
        }

        public func deleteMessagesInteractively(messageIds: [MessageId], type: InteractiveMessagesDeletionType, deleteAllInGroup: Bool = false) -> Signal<Void, NoError> {
            self.account.stateManager.messagesRemovedContext.addIsMessagesDeletedInteractively(ids: messageIds.map { id -> DeletedMessageId in
                if id.namespace == Namespaces.Message.Cloud && (id.peerId.namespace == Namespaces.Peer.CloudUser || id.peerId.namespace == Namespaces.Peer.CloudGroup) {
                    return .global(id.id)
                } else {
                    return .messageId(id)
                }
            })
            
            return _internal_deleteMessagesInteractively(account: self.account, messageIds: messageIds, type: type, deleteAllInGroup: deleteAllInGroup)
        }

        public func clearHistoryInteractively(peerId: PeerId, threadId: Int64?, type: InteractiveHistoryClearingType) -> Signal<Void, NoError> {
            return _internal_clearHistoryInteractively(postbox: self.account.postbox, peerId: peerId, threadId: threadId, type: type)
        }

        public func clearAuthorHistory(peerId: PeerId, memberId: PeerId) -> Signal<Void, NoError> {
            return _internal_clearAuthorHistory(account: self.account, peerId: peerId, memberId: memberId)
        }

        public func requestEditMessage(messageId: MessageId, text: String, media: RequestEditMessageMedia, entities: TextEntitiesMessageAttribute?, richText: RichTextMessageAttribute?, inlineStickers: [MediaId: Media], webpagePreviewAttribute: WebpagePreviewMessageAttribute? = nil, invertMediaAttribute: InvertMediaMessageAttribute? = nil, disableUrlPreview: Bool = false, scheduleInfoAttribute: OutgoingScheduleInfoMessageAttribute? = nil) -> Signal<RequestEditMessageResult, RequestEditMessageError> {
            return _internal_requestEditMessage(account: self.account, messageId: messageId, text: text, media: media, entities: entities, richText: richText, inlineStickers: inlineStickers, webpagePreviewAttribute: webpagePreviewAttribute, disableUrlPreview: disableUrlPreview, scheduleInfoAttribute: scheduleInfoAttribute, invertMediaAttribute: invertMediaAttribute)
        }

        public func requestEditLiveLocation(messageId: MessageId, stop: Bool, coordinate: (latitude: Double, longitude: Double, accuracyRadius: Int32?)?, heading: Int32?, proximityNotificationRadius: Int32?, extendPeriod: Int32?) -> Signal<Void, NoError> {
            return _internal_requestEditLiveLocation(postbox: self.account.postbox, network: self.account.network, stateManager: self.account.stateManager, messageId: messageId, stop: stop, coordinate: coordinate, heading: heading, proximityNotificationRadius: proximityNotificationRadius, extendPeriod: extendPeriod)
        }

        public func addSecretChatMessageScreenshot(peerId: PeerId) -> Signal<Never, NoError> {
            return _internal_addSecretChatMessageScreenshot(account: self.account, peerId: peerId)
            |> ignoreValues
        }

        public func forwardGameWithScore(messageId: MessageId, to peerId: PeerId, threadId: Int64?, as senderPeerId: PeerId?) -> Signal<Void, NoError> {
            return _internal_forwardGameWithScore(account: self.account, messageId: messageId, to: peerId, threadId: threadId, as: senderPeerId)
        }

        public func sendBotGame(botPeerId: PeerId, game: String, to peerId: PeerId, threadId: Int64?) -> Signal<Void, SendBotGameError> {
            return _internal_sendBotGame(account: self.account, botPeerId: botPeerId, game: game, to: peerId, threadId: threadId)
        }

        public func retryEphemeralOutgoingMessage(messageId: MessageId) -> Signal<MessageId?, NoError> {
            return _internal_retryEphemeralOutgoingMessage(account: self.account, messageId: messageId)
        }

        public func revertAnchoredEphemeralMessage(messageId: MessageId) -> Signal<Never, NoError> {
            return _internal_revertAnchoredEphemeralMessage(account: self.account, messageId: messageId)
        }

        public func refreshWelcomeMessages(peerId: PeerId) -> Signal<Void, NoError> {
            return _internal_refreshWelcomeMessages(account: self.account, peerId: peerId)
        }

        public func deleteAllWelcomeMessages(peerId: PeerId) -> Signal<Void, NoError> {
            return _internal_deleteAllWelcomeMessages(account: self.account, peerId: peerId)
        }

        public func requestUpdatePinnedMessage(peerId: PeerId, update: PinnedMessageUpdate) -> Signal<Void, UpdatePinnedMessageError> {
            return _internal_requestUpdatePinnedMessage(account: self.account, peerId: peerId, update: update)
        }

        public func requestUnpinAllMessages(peerId: PeerId, threadId: Int64?) -> Signal<Never, UpdatePinnedMessageError> {
            return _internal_requestUnpinAllMessages(account: self.account, peerId: peerId, threadId: threadId)
        }

        /// `atMessageId` is a comment's id in the discussion group's id space (a link's `?comment=`): the group
        /// may not be known before the thread is fetched.
        public func fetchChannelReplyThreadMessage(messageId: MessageId, atMessageId: MessageId.Id?) -> Signal<ChatReplyThreadMessage, FetchChannelReplyThreadMessageError> {
            return _internal_fetchChannelReplyThreadMessage(account: self.account, messageId: messageId, atMessageId: atMessageId)
        }

        #if DEBUG
        public func debugResetDiscussionCaches(posts: [(username: String, postId: Int32)], dropPosts: Bool) -> Signal<Never, NoError> {
            return _internal_debugResetDiscussionCaches(account: self.account, posts: posts, dropPosts: dropPosts)
        }
        
        public func debugResetForumHistory(usernames: [String]) -> Signal<Never, NoError> {
            return _internal_debugResetForumHistory(account: self.account, usernames: usernames)
        }
        #endif

        public func inviteUsersToBot(botPeerId: PeerId, userPeerIds: [PeerId]) -> Signal<Void, InviteUsersToBotError> {
            return _internal_inviteUsersToBot(account: self.account, botPeerId: botPeerId, userPeerIds: userPeerIds)
        }

        public func requestStartBot(botPeerId: PeerId, payload: String?) -> Signal<Void, NoError> {
            return _internal_requestStartBot(account: self.account, botPeerId: botPeerId, payload: payload)
        }

        public func requestStartBotInGroup(botPeerId: PeerId, groupPeerId: PeerId, payload: String?) -> Signal<StartBotInGroupResult, RequestStartBotInGroupError> {
            return _internal_requestStartBotInGroup(account: self.account, botPeerId: botPeerId, groupPeerId: groupPeerId, payload: payload)
        }

        public func markAllChatsAsRead() -> Signal<Void, NoError> {
            return _internal_markAllChatsAsRead(postbox: self.account.postbox, network: self.account.network, stateManager: self.account.stateManager)
        }

        public func getMessagesLoadIfNecessary(_ messageIds: [MessageId], strategy: GetMessagesStrategy = .cloud(skipLocal: false)) -> Signal<GetMessagesResult, GetMessagesError> {
            return _internal_getMessagesLoadIfNecessary(messageIds, postbox: self.account.postbox, network: self.account.network, accountPeerId: self.account.peerId, strategy: strategy)
        }

        public func markMessageContentAsConsumedInteractively(messageId: MessageId) -> Signal<Void, NoError> {
            return _internal_markMessageContentAsConsumedInteractively(postbox: self.account.postbox, messageId: messageId)
        }

        public func installInteractiveReadMessagesAction(peerId: PeerId, threadId: Int64?) -> Disposable {
            return _internal_installInteractiveReadMessagesAction(postbox: self.account.postbox, stateManager: self.account.stateManager, peerId: peerId, threadId: threadId)
        }
        
        public func installInteractiveReadReactionsAction(peerId: PeerId, getVisibleRange: @escaping () -> VisibleMessageRange?, didReadReactionsInMessages: @escaping ([MessageId: [ReactionsMessageAttribute.RecentPeer]]) -> Void) -> Disposable {
            return _internal_installInteractiveReadReactionsAction(postbox: self.account.postbox, stateManager: self.account.stateManager, peerId: peerId, getVisibleRange: getVisibleRange, didReadReactionsInMessages: didReadReactionsInMessages)
        }

        public func requestMessageSelectPollOption(messageId: MessageId, opaqueIdentifiers: [Data]) -> Signal<TelegramMediaPoll?, RequestMessageSelectPollOptionError> {
            return _internal_requestMessageSelectPollOption(account: self.account, messageId: messageId, opaqueIdentifiers: opaqueIdentifiers)
        }

        public func requestClosePoll(messageId: MessageId) -> Signal<Void, NoError> {
            return _internal_requestClosePoll(postbox: self.account.postbox, network: self.account.network, stateManager: self.account.stateManager, messageId: messageId)
        }

        public func addPollOption(messageId: MessageId, text: String, entities: [MessageTextEntity] = [], mediaReference: AnyMediaReference? = nil) -> Signal<Never, AddPollOptionError> {
            return _internal_addPollOption(account: self.account, messageId: messageId, text: text, entities: entities, mediaReference: mediaReference)
        }
        
        public func deletePollOption(messageId: MessageId, opaqueIdentifier: Data) -> Signal<Never, DeletePollOptionError> {
            return _internal_deletePollOption(account: self.account, messageId: messageId, opaqueIdentifier: opaqueIdentifier)
        }

        public func pollResults(messageId: MessageId, poll: TelegramMediaPoll) -> PollResultsContext {
            return PollResultsContext(account: self.account, messageId: messageId, poll: poll)
        }

        public func requestUpdateTodoMessageItems(messageId: MessageId, completedIds: [Int32], incompletedIds: [Int32]) -> Signal<Never, RequestUpdateTodoMessageError> {
            return _internal_requestUpdateTodoMessageItems(account: self.account, messageId: messageId, completedIds: completedIds, incompletedIds: incompletedIds)
        }
        
        public func appendTodoMessageItems(messageId: MessageId, items: [TelegramMediaTodo.Item]) -> Signal<Never, AppendTodoMessageError> {
            return _internal_appendTodoMessageItems(account: self.account, messageId: messageId, items: items)
        }
        
        public func earliestUnseenPersonalMentionMessage(peerId: PeerId, threadId: Int64?) -> Signal<EarliestUnseenPersonalMentionMessageResult, NoError> {
            let account = self.account
            return _internal_earliestUnseenMessage(account: self.account, key: MessageCounterKey(peerId: peerId, threadId: threadId, kind: .mention))
            |> mapToSignal { result -> Signal<EarliestUnseenPersonalMentionMessageResult, NoError> in
                switch result {
                case .loading:
                    return .single(result)
                case let .result(messageId):
                    if messageId == nil {
                        let _ = clearPeerUnseenPersonalMessagesInteractively(account: account, peerId: peerId, threadId: threadId).start()
                    }
                    return .single(result)
                }
            }
        }
        
        public func earliestUnseenPersonalReactionMessage(peerId: PeerId, threadId: Int64?) -> Signal<EarliestUnseenPersonalMentionMessageResult, NoError> {
            let account = self.account
            return _internal_earliestUnseenMessage(account: self.account, key: MessageCounterKey(peerId: peerId, threadId: threadId, kind: .reaction))
            |> mapToSignal { result -> Signal<EarliestUnseenPersonalMentionMessageResult, NoError> in
                switch result {
                case .loading:
                    return .single(result)
                case let .result(messageId):
                    if messageId == nil {
                        let _ = clearPeerUnseenReactionsAndPollVotesInteractively(account: account, peerId: peerId, threadId: threadId).start()
                    }
                    return .single(result)
                }
            }
        }
        
        public func earliestUnseenPollVoteMessage(peerId: PeerId, threadId: Int64?) -> Signal<EarliestUnseenPersonalMentionMessageResult, NoError> {
            let account = self.account
            return _internal_earliestUnseenMessage(account: self.account, key: MessageCounterKey(peerId: peerId, threadId: threadId, kind: .pollVote))
            |> mapToSignal { result -> Signal<EarliestUnseenPersonalMentionMessageResult, NoError> in
                switch result {
                case .loading:
                    return .single(result)
                case let .result(messageId):
                    if messageId == nil {
                        let _ = clearPeerUnseenReactionsAndPollVotesInteractively(account: account, peerId: peerId, threadId: threadId).start()
                    }
                    return .single(result)
                }
            }
        }

        public func exportMessageLink(peerId: PeerId, messageId: MessageId, isThread: Bool = false) -> Signal<String?, NoError> {
            return _internal_exportMessageLink(postbox: self.account.postbox, network: self.account.network, peerId: peerId, messageId: messageId, isThread: isThread)
        }
        
        public func enqueueOutgoingMessage(
            to peerId: EnginePeer.Id,
            replyTo replyToMessageId: EngineMessageReplySubject?,
            threadId: Int64? = nil,
            storyId: StoryId? = nil,
            content: EngineOutgoingMessageContent,
            silentPosting: Bool = false,
            scheduleTime: Int32? = nil,
            sendPaidMessageStars: StarsAmount? = nil
        ) -> Signal<[MessageId?], NoError> {
            var message: EnqueueMessage?
            if case let .preparedInlineMessage(preparedInlineMessage) = content {
                message = self.outgoingMessageWithChatContextResult(to: peerId, threadId: nil, botId: preparedInlineMessage.botId, result: preparedInlineMessage.result, replyToMessageId: replyToMessageId, replyToStoryId: storyId, hideVia: true, silentPosting: silentPosting, scheduleTime: scheduleTime, sendPaidMessageStars: sendPaidMessageStars, postpone: false, correlationId: nil)
            } else if case let .contextResult(results, result) = content {
                message = self.outgoingMessageWithChatContextResult(to: peerId, threadId: nil, botId: results.botId, result: result, replyToMessageId: replyToMessageId, replyToStoryId: storyId, hideVia: true, silentPosting: silentPosting, scheduleTime: scheduleTime, sendPaidMessageStars: sendPaidMessageStars, postpone: false, correlationId: nil)
            } else {
                var attributes: [MessageAttribute] = []
                if silentPosting {
                    attributes.append(NotificationInfoMessageAttribute(flags: .muted))
                }
                if let scheduleTime = scheduleTime {
                     attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: scheduleTime, repeatPeriod: nil))
                }
                if let sendPaidMessageStars {
                    attributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
                }
                
                var text: String = ""
                var mediaReference: AnyMediaReference?
                switch content {
                case let .text(textValue, entities):
                    if !entities.isEmpty {
                        attributes.append(TextEntitiesMessageAttribute(entities: entities))
                    }
                    text = textValue
                case let .file(fileReference):
                    mediaReference = fileReference.abstract
                default:
                    fatalError()
                }
                message = .message(
                    text: text,
                    attributes: attributes,
                    inlineStickers: [:],
                    mediaReference: mediaReference,
                    threadId: threadId,
                    replyToMessageId: replyToMessageId,
                    replyToStoryId: storyId,
                    localGroupingKey: nil,
                    correlationId: nil,
                    bubbleUpEmojiOrStickersets: []
                )
            }
            
            guard let message = message else {
                return .complete()
            }
         
            return enqueueMessages(
                account: self.account,
                peerId: peerId,
                messages: [message]
            )
        }

        public func enqueueOutgoingMessageWithChatContextResult(to peerId: PeerId, threadId: Int64?, botId: PeerId, result: ChatContextResult, replyToMessageId: EngineMessageReplySubject? = nil, replyToStoryId: StoryId? = nil, hideVia: Bool = false, silentPosting: Bool = false, scheduleTime: Int32? = nil, sendPaidMessageStars: StarsAmount?, postpone: Bool = false, correlationId: Int64? = nil) -> Bool {
            return _internal_enqueueOutgoingMessageWithChatContextResult(account: self.account, to: peerId, threadId: threadId, botId: botId, result: result, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, hideVia: hideVia, silentPosting: silentPosting, scheduleTime: scheduleTime, sendPaidMessageStars: sendPaidMessageStars, postpone: postpone, correlationId: correlationId)
        }
        
        public func outgoingMessageWithChatContextResult(to peerId: PeerId, threadId: Int64?, botId: PeerId, result: ChatContextResult, replyToMessageId: EngineMessageReplySubject?, replyToStoryId: StoryId?, hideVia: Bool, silentPosting: Bool, scheduleTime: Int32?, sendPaidMessageStars: StarsAmount?, postpone: Bool, correlationId: Int64?) -> EnqueueMessage? {
            return _internal_outgoingMessageWithChatContextResult(to: peerId, threadId: threadId, botId: botId, result: result, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, hideVia: hideVia, silentPosting: silentPosting, scheduleTime: scheduleTime, sendPaidMessageStars: sendPaidMessageStars, postpone: postpone, correlationId: correlationId)
        }
        
        public func setMessageReactions(
            ids: [EngineMessage.Id],
            reactions: [UpdateMessageReaction]
        ) {
            let _ = updateMessageReactionsInteractively(
                account: self.account,
                messageIds: ids,
                reactions: reactions,
                isLarge: false,
                storeAsRecentlyUsed: false,
                add: false
            ).start()
        }
        
        public func addMessageReactions(
            ids: [EngineMessage.Id],
            reactions: [UpdateMessageReaction]
        ) {
            let _ = updateMessageReactionsInteractively(
                account: self.account,
                messageIds: ids,
                reactions: reactions,
                isLarge: false,
                storeAsRecentlyUsed: false,
                add: true
            ).startStandalone()
        }
        
        public func sendStarsReaction(id: EngineMessage.Id, count: Int, privacy: TelegramPaidReactionPrivacy?) -> Signal<TelegramPaidReactionPrivacy, NoError> {
            return _internal_sendStarsReactionsInteractively(account: self.account, messageId: id, count: count, privacy: privacy)
        }
        
        public func cancelPendingSendStarsReaction(id: EngineMessage.Id) {
            let _ = cancelPendingSendStarsReactionInteractively(account: self.account, messageId: id).startStandalone()
        }
        
        public func forceSendPendingSendStarsReaction(id: EngineMessage.Id) {
            let _ = _internal_forceSendPendingSendStarsReaction(account: self.account, messageId: id).startStandalone()
        }

        /// Refetches the message's reactions now, storing the users and chats of its top paid reactors; completes once
        /// they are stored (or at once on an error), unlike the throttled poll of visible messages.
        public func refreshMessageReactions(id: EngineMessage.Id) -> Signal<Never, NoError> {
            guard id.namespace == Namespaces.Message.Cloud else {
                return .complete()
            }
            return _internal_refreshMessageReactions(account: self.account, peerId: id.peerId, messageIds: [id])
            |> ignoreValues
        }
        
        public func forceSendPostponedPaidMessage(peerId: EnginePeer.Id) {
            let _ = _internal_forceSendPostponedPaidMessage(account: self.account, peerId: peerId).startStandalone()
        }
        
        public func updateStarsReactionPrivacy(id: EngineMessage.Id, privacy: TelegramPaidReactionPrivacy) -> Signal<Never, NoError> {
            return _internal_updateStarsReactionPrivacy(account: self.account, messageId: id, privacy: privacy)
        }

        public func requestChatContextResults(botId: PeerId, peerId: PeerId, query: String, location: Signal<(Double, Double)?, NoError> = .single(nil), offset: String, incompleteResults: Bool = false, staleCachedResults: Bool = false) -> Signal<RequestChatContextResultsResult?, RequestChatContextResultsError> {
            return _internal_requestChatContextResults(account: self.account, botId: botId, peerId: peerId, query: query, location: location, offset: offset, incompleteResults: incompleteResults, staleCachedResults: staleCachedResults)
        }

        public func removeRecentlyUsedHashtag(string: String) -> Signal<Void, NoError> {
            return _internal_removeRecentlyUsedHashtag(postbox: self.account.postbox, string: string)
        }

        public func recentlyUsedHashtags() -> Signal<[String], NoError> {
            return _internal_recentlyUsedHashtags(postbox: self.account.postbox)
        }

        /// The chat's active live locations. While it is subscribed, other people's that have not been updated for a
        /// while are fetched again, a transient error asked again with a backoff, and each is asked no sooner than
        /// 5 minutes after its last refetch ended (`liveLocationMessageIdsToRevalidate`, `LiveLocationRevalidations`).
        public func topPeerActiveLiveLocationMessages(peerId: EnginePeer.Id) -> Signal<(EnginePeer?, [EngineMessage]), NoError> {
            return _internal_topPeerActiveLiveLocationMessages(viewTracker: self.account.viewTracker, accountPeerId: self.account.peerId, peerId: peerId)
            |> map { peer, messages -> (EnginePeer?, [EngineMessage]) in
                return (peer.flatMap(EnginePeer.init), messages.map(EngineMessage.init))
            }
        }

        public func chatList(group: EngineChatList.Group, count: Int) -> Signal<EngineChatList, NoError> {
            let accountPeerId = self.account.peerId
            return self.account.postbox.tailChatListView(groupId: group._asGroup(), count: count, summaryComponents: ChatListEntrySummaryComponents())
            |> map { view -> EngineChatList in
                return EngineChatList(view.0, accountPeerId: accountPeerId)
            }
        }

        public func chatListPeers(group: EngineChatList.Group, filterPredicate: ChatListFilterPredicate?, count: Int) -> Signal<([EnginePeer], Bool), NoError> {
            return self.account.viewTracker.tailChatListView(groupId: group._asGroup(), filterPredicate: filterPredicate, count: count)
            |> map { view, _ in
                let peers = view.entries.reversed().compactMap { entry -> EnginePeer? in
                    if case let .MessageEntry(data) = entry {
                        return data.renderedPeer.peer.flatMap(EnginePeer.init)
                    }
                    return nil
                }
                return (peers, view.earlierIndex != nil)
            }
        }

        public func peerThreads(peerId: EnginePeer.Id, isMonoforum: Bool) -> Signal<([(id: Int64, peer: EnginePeer?, data: MessageHistoryThreadData?)], Bool), NoError> {
            let key: PostboxViewKey = isMonoforum ? .savedMessagesIndex(peerId: peerId) : .messageHistoryThreadIndex(id: peerId, summaryComponents: ChatListEntrySummaryComponents())
            return self.account.postbox.combinedView(keys: [key])
            |> map { views -> ([(id: Int64, peer: EnginePeer?, data: MessageHistoryThreadData?)], Bool) in
                if let view = views.views[key] as? MessageHistoryThreadIndexView {
                    let items = view.items.compactMap { item -> (id: Int64, peer: EnginePeer?, data: MessageHistoryThreadData?)? in
                        guard let data = item.info.get(MessageHistoryThreadData.self) else { return nil }
                        return (item.id, nil, data)
                    }
                    return (items, view.isLoading)
                } else if let view = views.views[key] as? MessageHistorySavedMessagesIndexView {
                    let items = view.items.reversed().compactMap { item -> (id: Int64, peer: EnginePeer?, data: MessageHistoryThreadData?)? in
                        guard let peer = item.peer else { return nil }
                        return (item.id, EnginePeer(peer), nil)
                    }
                    return (items, view.isLoading)
                } else {
                    return ([], true)
                }
            }
        }

        public func callList(scope: EngineCallList.Scope, index: EngineMessage.Index, itemCount: Int) -> Signal<EngineCallList, NoError> {
            return self.account.viewTracker.callListView(
                type: scope == .all ? .all : .missed,
                index: index,
                count: itemCount
            )
            |> map { view -> EngineCallList in
                return EngineCallList(
                    items: view.entries.map { entry -> EngineCallList.Item in
                        switch entry {
                        case let .message(message, group):
                            return .message(message: EngineMessage(message), group: group.map(EngineMessage.init))
                        case let .hole(index):
                            return .hole(index)
                        }
                    },
                    hasEarlier: view.earlier != nil,
                    hasLater: view.later != nil
                )
            }
        }

        public func adMessages(peerId: PeerId, messageId: EngineMessage.Id? = nil, activateManually: Bool = false) -> AdMessagesHistoryContext {
            return AdMessagesHistoryContext(account: self.account, peerId: peerId, messageId: messageId, activateManually: activateManually)
        }

        public func messageReadStats(id: MessageId) -> Signal<MessageReadStats?, NoError> {
            return _internal_messageReadStats(account: self.account, id: id)
        }
        
        public func getPreparedInlineMessage(botId: EnginePeer.Id, id: String) -> Signal<PreparedInlineMessage?, NoError> {
            return _internal_getPreparedInlineMessage(account: self.account, botId: botId, id: id)
        }
        
        public func checkBotDownload(botId: EnginePeer.Id, fileName: String, url: String) -> Signal<Bool, NoError> {
            return _internal_checkBotDownload(account: self.account, botId: botId, fileName: fileName, url: url)
        }

        public func requestCancelLiveLocation(ids: [MessageId]) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                for id in ids {
                    transaction.updateMessage(id, update: { currentMessage in
                        var storeForwardInfo: StoreMessageForwardInfo?
                        if let forwardInfo = currentMessage.forwardInfo {
                            storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
                        }
                        var updatedMedia = currentMessage.media
                        let timestamp = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                        for i in 0 ..< updatedMedia.count {
                            if let media = updatedMedia[i] as? TelegramMediaMap, let _ = media.liveBroadcastingTimeout {
                                updatedMedia[i] = TelegramMediaMap(latitude: media.latitude, longitude: media.longitude, heading: media.heading, accuracyRadius: media.accuracyRadius, venue: media.venue, liveBroadcastingTimeout: max(0, timestamp - currentMessage.timestamp - 1), liveProximityNotificationRadius: nil)
                            }
                        }
                        return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: currentMessage.attributes, media: updatedMedia))
                    })
                }
            }
            |> ignoreValues
        }

        public func activeLiveLocationMessages() -> Signal<[EngineMessage], NoError> {
            let viewKey: PostboxViewKey = .localMessageTag(.OutgoingLiveLocation)
            return self.account.postbox.combinedView(keys: [viewKey])
            |> map { view in
                if let view = view.views[viewKey] as? LocalMessageTagsView {
                    return view.messages.values.map(EngineMessage.init)
                } else {
                    return []
                }
            }
        }

        public func sparseMessageList(peerId: EnginePeer.Id, threadId: Int64?, tag: EngineMessage.Tags, initialMessageIndex: MessageIndex? = nil) -> SparseMessageList {
            return SparseMessageList(account: self.account, peerId: peerId, threadId: threadId, messageTag: tag, initialMessageIndex: initialMessageIndex)
        }

        public func sparseMessageCalendar(peerId: EnginePeer.Id, threadId: Int64?, tag: EngineMessage.Tags, displayMedia: Bool) -> SparseMessageCalendar {
            return SparseMessageCalendar(account: self.account, peerId: peerId, threadId: threadId, messageTag: tag, displayMedia: displayMedia)
        }

        public func refreshMessageTagStats(peerId: EnginePeer.Id, threadId: Int64?, tags: [EngineMessage.Tags]) -> Signal<Never, NoError> {
            let account = self.account
            return self.account.postbox.transaction { transaction -> (Api.InputPeer?, Api.InputPeer?) in
                let chatPeer = transaction.getPeer(peerId)
                var inputSavedPeer: Api.InputPeer?
                if let threadId {
                    if peerId == account.peerId {
                        inputSavedPeer = transaction.getPeer(PeerId(threadId)).flatMap(apiInputPeer)
                    } else if let channel = chatPeer as? TelegramChannel, channel.isMonoForum {
                        inputSavedPeer = transaction.getPeer(PeerId(threadId)).flatMap(apiInputPeer)
                    }
                }
                return (chatPeer.flatMap(apiInputPeer), inputSavedPeer)
            }
            |> mapToSignal { inputPeer, inputSavedPeer -> Signal<Never, NoError> in
                guard let inputPeer = inputPeer else {
                    return .complete()
                }
                var signals: [Signal<(count: Int32?, topId: Int32?), NoError>] = []
                for tag in tags {
                    guard let filter = messageFilterForTagMask(tag) else {
                        signals.append(.single((nil, nil)))
                        continue
                    }
                    
                    var flags: Int32 = 0
                    var topMsgId: Int32?
                    if let threadId {
                        if peerId == account.peerId || inputSavedPeer != nil {
                            if inputSavedPeer != nil {
                                flags |= (1 << 2)
                            }
                        } else {
                            flags |= (1 << 1)
                            topMsgId = Int32(clamping: threadId)
                        }
                    }
                    
                    signals.append(self.account.network.request(Api.functions.messages.search(flags: flags, peer: inputPeer, q: "", fromId: nil, savedPeerId: inputSavedPeer, savedReaction: nil, topMsgId: topMsgId, filter: filter, minDate: 0, maxDate: 0, offsetId: 0, addOffset: 0, limit: 1, maxId: 0, minId: 0, hash: 0))
                    |> map { result -> (count: Int32?, topId: Int32?) in
                        switch result {
                        case let .messagesSlice(messagesSliceData):
                            let (count, messages) = (messagesSliceData.count, messagesSliceData.messages)
                            return (count, messages.first?.id(namespace: Namespaces.Message.Cloud)?.id)
                        case let .channelMessages(channelMessagesData):
                            let (count, messages) = (channelMessagesData.count, channelMessagesData.messages)
                            return (count, messages.first?.id(namespace: Namespaces.Message.Cloud)?.id)
                        case let .messages(messagesData):
                            let messages = messagesData.messages
                            return (Int32(messages.count), messages.first?.id(namespace: Namespaces.Message.Cloud)?.id)
                        case .messagesNotModified:
                            return (nil, nil)
                        }
                    }
                    |> `catch` { _ -> Signal<(count: Int32?, topId: Int32?), NoError> in
                        return .single((nil, nil))
                    })
                }
                return combineLatest(signals)
                |> mapToSignal { counts -> Signal<Never, NoError> in
                    return account.postbox.transaction { transaction in
                        for i in 0 ..< tags.count {
                            let (count, maxId) = counts[i]
                            if let count = count {
                                if count == 0, peerId == account.peerId, let threadId {
                                    var localCount = 0
                                    var maxId: Int32 = 1
                                    transaction.scanMessages(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud, tag: tags[i], { message in
                                        localCount += 1
                                        maxId = max(maxId, message.id.id)
                                        return true
                                    })
                                    transaction.replaceMessageTagSummary(peerId: peerId, threadId: threadId, tagMask: tags[i], namespace: Namespaces.Message.Cloud, customTag: nil, count: Int32(localCount), maxId: maxId)
                                } else {
                                    transaction.replaceMessageTagSummary(peerId: peerId, threadId: threadId, tagMask: tags[i], namespace: Namespaces.Message.Cloud, customTag: nil, count: count, maxId: maxId ?? 1)
                                }
                            }
                        }
                    }
                    |> ignoreValues
                }
            }
        }
        
        public func messageReactionList(message: EngineMessage, readStats: MessageReadStats?, reaction: MessageReaction.Reaction?) -> EngineMessageReactionListContext {
            return EngineMessageReactionListContext(account: self.account, message: message, readStats: readStats, reaction: reaction)
        }
        
        public func translate(text: String, toLang: String, entities: [MessageTextEntity] = [], tone: TranslationTone = .neutral, messageId: EngineMessage.Id? = nil) -> Signal<(String, [MessageTextEntity])?, TranslationError> {
            if let messageId = messageId {
                return self.account.postbox.transaction { transaction -> Api.InputPeer? in
                    return transaction.getPeer(messageId.peerId).flatMap(apiInputPeer)
                }
                |> castError(TranslationError.self)
                |> mapToSignal { inputPeer in
                    return _internal_translate(network: self.account.network, text: text, toLang: toLang, entities: entities, tone: tone, peer: inputPeer, messageId: messageId.id)
                }
            } else {
                return _internal_translate(network: self.account.network, text: text, toLang: toLang, entities: entities, tone: tone)
            }
        }
        
        public func composeMessageWithAI(text: String, entities: [MessageTextEntity], proofread: Bool = false, translateToLang: String? = nil, changeStyle: TelegramComposeAIMessageMode.CloudStyle.Reference? = nil, emojify: Bool = false) -> Signal<(String, [MessageTextEntity]), TranslationError> {
            return _internal_composeMessageWithAI(account: self.account, text: text, entities: entities, proofread: proofread, translateToLang: translateToLang, changeStyle: changeStyle, emojify: emojify)
        }

        /// Saves the chat's AI composer style on the server ("Always use in this chat"; nil resets it). Read it with
        /// `TelegramEngine.EngineData.Item.Peer.AiComposeStyle`.
        public func setAiComposeChatStyle(peerId: EnginePeer.Id, style: AiComposeChatStyle?) -> Signal<Never, SetAiComposeChatStyleError> {
            return _internal_setAiComposeChatStyle(account: self.account, peerId: peerId, style: style)
        }

        public func composeRichMessageWithAI(instantPage: InstantPage?, proofread: Bool = false, translateToLang: String? = nil, changeStyle: TelegramComposeAIMessageMode.CloudStyle.Reference? = nil, customPrompt: String? = nil, emojify: Bool = false) -> Signal<InstantPage, TranslationError> {
            return _internal_composeRichMessageWithAI(account: self.account, instantPage: instantPage, proofread: proofread, translateToLang: translateToLang, changeStyle: changeStyle, customPrompt: customPrompt, emojify: emojify)
        }
        
        public func createAITextStyle(displayAuthor: Bool, emojiFileId: Int64, title: String, prompt: String) -> Signal<TelegramComposeAIMessageMode.CloudStyle, CreateAITextStyleError> {
            return _internal_createAITextStyle(account: self.account, displayAuthor: displayAuthor, emojiFileId: emojiFileId, title: title, prompt: prompt)
        }
        
        public func editAITextStyle(id: Int64, accessHash: Int64, displayAuthor: Bool, emojiFileId: Int64, title: String, prompt: String) -> Signal<TelegramComposeAIMessageMode.CloudStyle, EditAITextStyleError> {
            return _internal_editAITextStyle(account: self.account, id: id, accessHash: accessHash, displayAuthor: displayAuthor, emojiFileId: emojiFileId, title: title, prompt: prompt)
        }
        
        public func deleteAITextStyle(id: Int64, accessHash: Int64) -> Signal<Never, DeleteAITextStyleError> {
            return _internal_deleteAITextStyle(account: self.account, id: id, accessHash: accessHash)
        }

        public func unsaveAITextStyle(id: Int64, accessHash: Int64) -> Signal<Never, DeleteAITextStyleError> {
            return _internal_unsaveAITextStyle(account: self.account, id: id, accessHash: accessHash)
        }

        public func getAIComposeToneExample(slug: String, num: Int32) -> Signal<TelegramAIComposeToneExample?, NoError> {
            return _internal_getAIComposeToneExample(network: self.account.network, slug: slug, num: num)
        }

        public func getAIComposeToneExample(reference: TelegramComposeAIMessageMode.CloudStyle.Reference, num: Int32) -> Signal<TelegramAIComposeToneExample?, NoError> {
            return _internal_getAIComposeToneExample(network: self.account.network, tone: reference, num: num)
        }

        public func translate(texts: [(String, [MessageTextEntity])], toLang: String, tone: TranslationTone = .neutral) -> Signal<[(String, [MessageTextEntity])], TranslationError> {
            return _internal_translateTexts(network: self.account.network, texts: texts, toLang: toLang, tone: tone)
        }

        /// `storeTranslation: false` leaves the message as it is: a translation shown on its own (the translation
        /// sheet) must not replace the one the chat's automatic translation keeps on the message.
        public func translateRichMessage(messageId: EngineMessage.Id, toLang: String, tone: TranslationTone = .neutral, storeTranslation: Bool = true) -> Signal<InstantPage?, TranslationError> {
            let account = self.account
            return account.postbox.transaction { transaction -> Api.InputPeer? in
                return transaction.getPeer(messageId.peerId).flatMap(apiInputPeer)
            }
            |> castError(TranslationError.self)
            |> mapToSignal { inputPeer -> Signal<InstantPage?, TranslationError> in
                guard let inputPeer else {
                    return .fail(.generic)
                }
                return _internal_translateRichMessages(account: account, inputPeer: inputPeer, messageIds: [messageId], toLang: toLang, tone: tone, storeTranslation: storeTranslation)
                |> map { pages in
                    return pages[messageId]
                }
            }
        }
        
        public func translateMessages(messageIds: [EngineMessage.Id], fromLang: String?, toLang: String, enableLocalIfPossible: Bool, tone: TranslationTone = .neutral) -> Signal<Never, TranslationError> {
            return _internal_translateMessages(account: self.account, messageIds: messageIds, fromLang: fromLang, toLang: toLang, enableLocalIfPossible: enableLocalIfPossible, tone: tone)
        }
        
        public func togglePeerMessagesTranslationHidden(peerId: EnginePeer.Id, hidden: Bool) -> Signal<Never, NoError> {
            return _internal_togglePeerMessagesTranslationHidden(account: self.account, peerId: peerId, hidden: hidden)
        }
        
        public func summarizeMessage(messageId: EngineMessage.Id, translateToLang: String?) -> Signal<Never, SummarizeError> {
            return _internal_summarizeMessage(account: self.account, messageId: messageId, translateToLang: translateToLang)
        }
        
        #if os(macOS)
        public func transcribeAudioFile(data: Data, duration: Double) -> Signal<AudioFileTranscription, AudioFileTranscriptionError> {
            return _internal_transcribeAudioFile(account: self.account, data: data, duration: duration)
        }

        public func getTranscriptionLanguages(peerId: EnginePeer.Id? = nil) -> Signal<[String], NoError> {
            return _internal_getTranscriptionLanguages(account: self.account, peerId: peerId)
        }
        #endif

        public struct TranscriptionModel: Equatable {
            public let document: TelegramMediaFile
            public let languages: [String]
            public let version: Int32
        }

        /// The stored speech model list (`managedSynchronizeTranscriptionModels` keeps it fresh); updates as it changes.
        public func cachedTranscriptionModels() -> Signal<CachedTranscriptionModels?, NoError> {
            return _internal_cachedTranscriptionModels(postbox: self.account.postbox)
        }

        /// Asks for the list again as soon as the schedule allows (at most once a minute): the speech settings opened, or
        /// a model download failed.
        public func requestTranscriptionModelsRefresh() {
            transcriptionModelsRefreshRequests.putNext(Void())
        }

        /// Asks for the list now (Debug Settings ▸ Speech Models ▸ Refresh List).
        public func refreshTranscriptionModels() -> Signal<Never, NoError> {
            return _internal_refreshTranscriptionModels(postbox: self.account.postbox, network: self.account.network)
        }

        public func getTranscriptionModels(version: Int32) -> Signal<[TranscriptionModel], MTRpcError> {
            return self.account.network.request(Api.functions.messages.getTranscriptionModels(version: version), automaticFloodWait: false)
            |> map { models in
                return models.compactMap { model in
                    guard case let .transcriptionModel(data) = model, let document = telegramMediaFileFromApiDocument(data.document, altDocuments: nil) else {
                        return nil
                    }
                    return TranscriptionModel(document: document, languages: data.languages, version: data.version)
                }
            }
        }

        public func transcribeAudio(messageId: MessageId) -> Signal<EngineAudioTranscriptionResult, NoError> {
            return _internal_transcribeAudio(postbox: self.account.postbox, network: self.account.network, messageId: messageId)
        }
                
        public func storeLocallyTranscribedAudio(messageId: MessageId, text: String, isFinal: Bool, error: AudioTranscriptionMessageAttribute.TranscriptionError?) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                transaction.updateMessage(messageId, update: { currentMessage in
                    let storeForwardInfo = currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init)
                    var attributes = currentMessage.attributes.filter { !($0 is AudioTranscriptionMessageAttribute) }
                    
                    attributes.append(AudioTranscriptionMessageAttribute(id: 0, text: text, isPending: !isFinal, didRate: false, error: error))
                    
                    return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
                })
            }
            |> ignoreValues
        }
        
        /// Sets one key of the message's local derived data, keeping its other keys; nil removes the key. (The variant
        /// below replaces all of it.)
        public func storeLocallyDerivedData(messageId: MessageId, key: String, value: CodableEntry?) -> Signal<Never, NoError> {
            return _internal_storeLocallyDerivedData(postbox: self.account.postbox, messageId: messageId, key: key, value: value)
        }

        public func storeLocallyDerivedData(messageId: MessageId, data: [String: CodableEntry]) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                transaction.updateMessage(messageId, update: { currentMessage in
                    let storeForwardInfo = currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init)
                    var attributes = currentMessage.attributes.filter { !($0 is DerivedDataMessageAttribute) }
                    
                    if !data.isEmpty {
                        attributes.append(DerivedDataMessageAttribute(data: data))
                    }
                    
                    return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
                })
            }
            |> ignoreValues
        }
        
        /// Removes the transcriptions this device made of voice and video messages, in every chat of the chat list and
        /// the archive: a message whose local derived data holds one of `derivedKeys` (the device's marks) loses those keys
        /// and its transcription, where that is the device's (`id` 0; a server's is never touched). A debug tool (the
        /// on-device speech guide's "delete the transcriptions made on this device", offered by Android in beta builds
        /// only). The count of messages changed.
        public func deleteLocallyMadeTranscriptions(derivedKeys: [String]) -> Signal<Int, NoError> {
            return self.account.postbox.transaction { transaction -> Int in
                var peerIds = Set<PeerId>()
                for groupId in [PeerGroupId.root, PeerGroupId.group(1)] {
                    for peer in transaction.getChatListPeers(groupId: groupId, filterPredicate: nil, additionalFilter: nil) {
                        peerIds.insert(peer.id)
                    }
                }
                var messageIds: [MessageId] = []
                for peerId in peerIds {
                    for namespace in [Namespaces.Message.Cloud, Namespaces.Message.SecretIncoming, Namespaces.Message.Local] {
                        transaction.scanMessages(peerId: peerId, namespace: namespace, tag: .voiceOrInstantVideo, { message in
                            if let data = message.derivedDataAttribute?.data, derivedKeys.contains(where: { data[$0] != nil }) {
                                messageIds.append(message.id)
                            }
                            return true
                        })
                    }
                }
                for messageId in messageIds {
                    transaction.updateMessage(messageId, update: { currentMessage in
                        let storeForwardInfo = currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init)
                        var data = currentMessage.derivedDataAttribute?.data ?? [:]
                        for key in derivedKeys {
                            data[key] = nil
                        }
                        var attributes = currentMessage.attributes.filter { attribute in
                            if attribute is DerivedDataMessageAttribute {
                                return false
                            }
                            if let transcription = attribute as? AudioTranscriptionMessageAttribute, transcription.id == 0 {
                                return false
                            }
                            return true
                        }
                        if !data.isEmpty {
                            attributes.append(DerivedDataMessageAttribute(data: data))
                        }
                        return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
                    })
                }
                return messageIds.count
            }
        }

        public func updateLocallyDerivedData(messageId: MessageId, update: @escaping ([String: CodableEntry]) -> [String: CodableEntry]) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                transaction.updateMessage(messageId, update: { currentMessage in
                    let storeForwardInfo = currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init)
                    var attributes = currentMessage.attributes
                    var data: [String: CodableEntry] = [:]
                    if let index = attributes.firstIndex(where: { $0 is DerivedDataMessageAttribute }) {
                        data = (attributes[index] as? DerivedDataMessageAttribute)?.data ?? [:]
                        attributes.remove(at: index)
                    }
                    data = update(data)
                    
                    if !data.isEmpty {
                        attributes.append(DerivedDataMessageAttribute(data: data))
                    }
                    
                    return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
                })
            }
            |> ignoreValues
        }
        
        public func rateAudioTranscription(messageId: MessageId, id: Int64, isGood: Bool) -> Signal<Never, NoError> {
            return _internal_rateAudioTranscription(postbox: self.account.postbox, network: self.account.network, messageId: messageId, id: id, isGood: isGood)
        }
        
        public func requestWebView(peerId: PeerId, botId: PeerId, url: String?, payload: String?, themeParams: [String: Any]?, fromMenu: Bool, replyToMessageId: MessageId?, threadId: Int64?) -> Signal<RequestWebViewResult, RequestWebViewError> {
            return _internal_requestWebView(postbox: self.account.postbox, network: self.account.network, stateManager: self.account.stateManager, peerId: peerId, botId: botId, url: url, payload: payload, themeParams: themeParams, fromMenu: fromMenu, replyToMessageId: replyToMessageId, threadId: threadId)
        }
        
        public func requestSimpleWebView(botId: PeerId, url: String?, source: RequestSimpleWebViewSource, themeParams: [String: Any]?) -> Signal<RequestWebViewResult, RequestWebViewError> {
            return _internal_requestSimpleWebView(postbox: self.account.postbox, network: self.account.network, botId: botId, url: url, source: source, themeParams: themeParams)
        }
        
        public func requestMainWebView(peerId: PeerId, botId: PeerId, source: RequestSimpleWebViewSource, themeParams: [String: Any]?, compact: Bool, fullscreen: Bool) -> Signal<RequestWebViewResult, RequestWebViewError> {
            return _internal_requestMainWebView(postbox: self.account.postbox, network: self.account.network, peerId: peerId, botId: botId, source: source, themeParams: themeParams, compact: compact, fullscreen: fullscreen)
        }
        
        public func requestChatJoinWebView(queryId: Int64, themeParams: [String: Any]?) -> Signal<RequestWebViewResult, RequestWebViewError> {
            return _internal_requestChatJoinWebView(network: self.account.network, queryId: queryId, themeParams: themeParams)
        }

        public func requestAppWebView(peerId: PeerId, appReference: BotAppReference, payload: String?, themeParams: [String: Any]?, compact: Bool, fullscreen: Bool, allowWrite: Bool) -> Signal<RequestWebViewResult, RequestWebViewError> {
            return _internal_requestAppWebView(postbox: self.account.postbox, network: self.account.network, stateManager: self.account.stateManager, peerId: peerId, appReference: appReference, payload: payload, themeParams: themeParams, compact: compact, fullscreen: fullscreen, allowWrite: allowWrite)
        }
                
        public func sendWebViewData(botId: PeerId, buttonText: String, data: String) -> Signal<Never, SendWebViewDataError> {
            return _internal_sendWebViewData(postbox: self.account.postbox, network: self.account.network, stateManager: self.account.stateManager, botId: botId, buttonText: buttonText, data: data)
        }
        
        public func canBotSendMessages(botId: PeerId) -> Signal<Bool, NoError> {
            return _internal_canBotSendMessages(postbox: self.account.postbox, network: self.account.network, botId: botId)
        }

        public func allowBotSendMessages(botId: PeerId) -> Signal<Never, NoError> {
            return _internal_allowBotSendMessages(postbox: self.account.postbox, network: self.account.network, stateManager: self.account.stateManager, botId: botId)
        }

        public func invokeBotCustomMethod(botId: PeerId, method: String, params: String) -> Signal<String, InvokeBotCustomMethodError> {
            return _internal_invokeBotCustomMethod(postbox: self.account.postbox, network: self.account.network, botId: botId, method: method, params: params)
        }
        
        public func refreshAttachMenuBots() {
            let _ = managedSynchronizeAttachMenuBots(accountPeerId: self.account.peerId, postbox: self.account.postbox, network: self.account.network, force: true).startStandalone()
        }
                
        public func addBotToAttachMenu(botId: PeerId, allowWrite: Bool) -> Signal<Bool, AddBotToAttachMenuError> {
            return _internal_addBotToAttachMenu(accountPeerId: self.account.peerId, postbox: self.account.postbox, network: self.account.network, botId: botId, allowWrite: allowWrite)
        }
        
        public func removeBotFromAttachMenu(botId: PeerId) -> Signal<Bool, NoError> {
            return _internal_removeBotFromAttachMenu(accountPeerId: self.account.peerId, postbox: self.account.postbox, network: self.account.network, botId: botId)
        }
        
        public func acceptAttachMenuBotDisclaimer(botId: PeerId) -> Signal<Never, NoError> {
            return _internal_acceptAttachMenuBotDisclaimer(postbox: self.account.postbox, botId: botId)
        }
        
        public func getAttachMenuBot(botId: PeerId, cached: Bool = false) -> Signal<AttachMenuBot, GetAttachMenuBotError> {
            return _internal_getAttachMenuBot(accountPeerId: self.account.peerId, postbox: self.account.postbox, network: self.account.network, botId: botId, cached: cached)
        }
        
        public func attachMenuBots() -> Signal<[AttachMenuBot], NoError> {
            return _internal_attachMenuBots(postbox: self.account.postbox)
        }
        
        public func attachMenuBotsUpdates() -> Signal<[AttachMenuBot], NoError> {
            return _internal_attachMenuBotsUpdates(postbox: self.account.postbox)
        }
        
        public func getBotApp(botId: PeerId, shortName: String, cached: Bool = false) -> Signal<BotApp, GetBotAppError> {
            return _internal_getBotApp(account: self.account, reference: .shortName(peerId: botId, shortName: shortName))
        }
        
        public func ensureMessagesAreLocallyAvailable(messages: [EngineMessage]) {
            let _ = self.account.postbox.transaction({ transaction in
                for message in messages {
                    _internal_storeMessageFromSearch(transaction: transaction, message: message._asMessage())
                }
            }).start()
        }
        
        public func findRandomMessage(peerId: EnginePeer.Id, namespace: EngineMessage.Id.Namespace, tag: EngineMessage.Tags, ignoreIds: ([EngineMessage.Id], Set<EngineMessage.Id>)) -> Signal<EngineMessage.Index?, NoError> {
            return self.account.postbox.transaction { transaction -> EngineMessage.Index? in
                return transaction.findRandomMessage(peerId: peerId, namespace: namespace, tag: tag, ignoreIds: ignoreIds)
            }
        }
        
        public func failedMessageGroup(id: EngineMessage.Id) -> Signal<[EngineMessage], NoError> {
            return self.account.postbox.transaction { transaction -> [EngineMessage] in
                return transaction.getMessageFailedGroup(id)?.map(EngineMessage.init) ?? []
            }
        }
        
        public func storedTailChatListView(groupId: EnginePeerGroupId, filterPredicate: EngineChatListFilterPredicate? = nil, count: Int, summaryComponents: EngineChatListEntrySummaryComponents) -> Signal<(EngineRawChatListView, EngineViewUpdateType), NoError> {
            return self.account.postbox.tailChatListView(groupId: groupId, filterPredicate: filterPredicate, count: count, summaryComponents: summaryComponents)
        }

        public func communityChatListItemSummaries(communityIds: [EnginePeer.Id]) -> Signal<[EnginePeer.Id: CommunityChatListItemSummary], NoError> {
            return TelegramCore.communityChatListItemSummaries(postbox: self.account.postbox, communityIds: communityIds)
        }

        public func tailChatListView(groupId: EnginePeerGroupId, filterPredicate: EngineChatListFilterPredicate? = nil, count: Int, shouldLoadCanMessagePeer: Bool = false) -> Signal<(EngineRawChatListView, EngineViewUpdateType), NoError> {
            return self.account.viewTracker.tailChatListView(groupId: groupId, filterPredicate: filterPredicate, count: count, shouldLoadCanMessagePeer: shouldLoadCanMessagePeer)
        }

        public func aroundChatListView(groupId: EnginePeerGroupId, filterPredicate: EngineChatListFilterPredicate? = nil, index: EngineChatListIndex, count: Int, shouldLoadCanMessagePeer: Bool = false) -> Signal<(EngineRawChatListView, EngineViewUpdateType), NoError> {
            return self.account.viewTracker.aroundChatListView(groupId: groupId, filterPredicate: filterPredicate, index: index, count: count, shouldLoadCanMessagePeer: shouldLoadCanMessagePeer)
        }

        public func chatListCounts(predicates: [EngineChatListFilterPredicate?]) -> Signal<[Int], NoError> {
            return self.account.postbox.transaction { transaction in
                predicates.map { $0.map(transaction.getChatCountMatchingPredicate) ?? 0 }
            }
        }

        public func latestChatListHole(groupId: EnginePeerGroupId) -> Signal<EngineChatListHole?, NoError> {
            let key = PostboxViewKey.allChatListHoles(groupId)
            return self.account.postbox.combinedView(keys: [key])
            |> map { ($0.views[key] as? AllChatListHolesView)?.latestHole }
            |> distinctUntilChanged
        }

        public func completeChatListPeers(groupIds: [EnginePeerGroupId]) -> Signal<[EnginePeer]?, NoError> {
            return self.account.postbox.transaction { transaction in
                guard groupIds.allSatisfy({ transaction.allChatListHoles(groupId: $0).isEmpty }) else { return nil }
                var seen = Set<EnginePeer.Id>()
                return groupIds.flatMap { transaction.chatListGetAllPeerIds(groupId: $0) }.compactMap { id in
                    seen.insert(id).inserted ? transaction.getPeer(id).map(EnginePeer.init) : nil
                }
            }
        }

        public func chatListPeerIds(groupId: EngineChatList.Group) -> Signal<[EnginePeer.Id], NoError> {
            return self.account.postbox.transaction { $0.chatListGetAllPeerIds(groupId: groupId._asGroup()) }
        }

        public func unreadChatListPeerIds(groupId: EngineChatList.Group, filterPredicate: ChatListFilterPredicate?) -> Signal<[EnginePeer.Id], NoError> {
            return self.account.postbox.transaction { transaction -> [EnginePeer.Id] in
                return transaction.getUnreadChatListPeerIds(groupId: groupId._asGroup(), filterPredicate: filterPredicate, additionalFilter: nil, stopOnFirstMatch: false)
            }
        }
        
        public func markAllChatsAsReadInteractively(items: [(groupId: EngineChatList.Group, filterPredicate: ChatListFilterPredicate?)]) -> Signal<Never, NoError> {
            let account = self.account
            return self.account.postbox.transaction { transaction -> Void in
                for (groupId, filterPredicate) in items {
                    _internal_markAllChatsAsReadInteractively(transaction: transaction, network: self.account.network, viewTracker: account.viewTracker, groupId: groupId._asGroup(), filterPredicate: filterPredicate)
                }
            }
            |> ignoreValues
        }
        
        public func getRelativeUnreadChatListIndex(filtered: Bool, position: EngineChatList.RelativePosition, groupId: EngineChatList.Group) -> Signal<EngineChatList.Item.Index?, NoError> {
            guard let position = position._asPosition() else {
                return .single(nil)
            }
            return self.account.postbox.transaction { transaction -> EngineChatList.Item.Index? in
                return transaction.getRelativeUnreadChatListIndex(filtered: filtered, position: position, groupId: groupId._asGroup()).flatMap(EngineChatList.Item.Index.chatList)
            }
        }
        
        public func togglePeersUnreadMarkInteractively(peerIds: [EnginePeer.Id], setToValue: Bool?) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                for peerId in peerIds {
                    _internal_togglePeerUnreadMarkInteractively(transaction: transaction, network: self.account.network, viewTracker: self.account.viewTracker, peerId: peerId, setToValue: setToValue)
                }
            }
            |> ignoreValues
        }
        
        public func togglePeerUnreadMarkInteractively(peerId: EnginePeer.Id, threadId: Int64, setToValue: Bool?) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                _internal_toggleForumThreadUnreadMarkInteractively(transaction: transaction, network: self.account.network, viewTracker: self.account.viewTracker, peerId: peerId, threadId: threadId, setToValue: setToValue)
            }
            |> ignoreValues
        }
        
        public func markForumThreadAsRead(peerId: EnginePeer.Id, threadId: Int64) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                _internal_markForumThreadAsReadInteractively(transaction: transaction, network: self.account.network, viewTracker: self.account.viewTracker, peerId: peerId, threadId: threadId)
            }
            |> ignoreValues
        }
        
        public func markForumThreadsAsRead(peerId: EnginePeer.Id, threadIds: [Int64]) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                for threadId in threadIds {
                    _internal_markForumThreadAsReadInteractively(transaction: transaction, network: self.account.network, viewTracker: self.account.viewTracker, peerId: peerId, threadId: threadId)
                }
            }
            |> ignoreValues
        }
        
        public func requestForumTopics(peerId: EnginePeer.Id, query: String? = nil, iconEmojiId: Int64? = nil, isClosed: Bool? = nil, offset: ForumTopicsPage.Offset? = nil, limit: Int32 = 100) -> Signal<ForumTopicsPage, RequestForumTopicsError> {
            return _internal_requestForumTopicsPage(account: self.account, peerId: peerId, query: query, iconEmojiId: iconEmojiId, isClosed: isClosed, offset: offset, limit: limit)
        }

        /// `iconEmojiId`: only the topics with that custom icon (a forum group's, not a bot's); `query` may then be nil.
        public func searchForumTopics(peerId: EnginePeer.Id, query: String?, iconEmojiId: Int64? = nil) -> Signal<[EngineChatList.Item], NoError> {
            return _internal_searchForumTopics(account: self.account, peerId: peerId, query: query, iconEmojiId: iconEmojiId)
        }
        
        public func editMessageFactCheck(messageId: EngineMessage.Id, text: String, entities: [MessageTextEntity]) -> Signal<Never, NoError> {
            return _internal_editMessageFactCheck(account: self.account, messageId: messageId, text: text, entities: entities)
        }
        
        public func deleteMessageFactCheck(messageId: EngineMessage.Id) -> Signal<Never, NoError> {
            return _internal_deleteMessageFactCheck(account: self.account, messageId: messageId)
        }
        
        public func getMessagesFactCheck(messageIds: [EngineMessage.Id]) -> Signal<Never, NoError> {
            return _internal_getMessagesFactCheck(account: self.account, messageIds: messageIds)
        }
        
        /// Debug: inserts `posts` into `peerId` as local widget messages (each post, then its photos), returning how many
        /// messages were added.
        public func debugInsertLocalWidgetMessages(peerId: EnginePeer.Id, posts: [EngineLocalWidgetPost]) -> Signal<Int, NoError> {
            return _internal_debugInsertLocalWidgetMessages(account: self.account, peerId: peerId, posts: posts)
        }

        /// widget-sandbox v0.2: polls the shared state of the widget `widgetId` (`messages.getWidgetPublicData`) while
        /// subscribed, with `messageId` as a carrier: a subscription is one widget on screen that watches. A new state is
        /// written into the stored widget of each registered message.
        public func pollWidgetPublicData(messageId: EngineMessage.Id, widgetId: Int64) -> Signal<Never, NoError> {
            return self.account.viewTracker.widgetPublicDataPolling.poll(messageId: messageId, widgetId: widgetId)
        }

        /// A message widget's request to its bot (widget-sandbox v0.2): the answer's `result`, or why there is none.
        public func requestBotWidgetQueryAnswer(messageId: EngineMessage.Id, data: Data, queryType: BotWidgetQueryType = .data(withWallet: false)) -> Signal<Data?, BotWidgetQueryError> {
            return _internal_requestBotWidgetQueryAnswer(postbox: self.account.postbox, network: self.account.network, messageId: messageId, data: data, queryType: queryType)
        }

        public func requestBotWidgetQueryAnswer(messageId: EngineMessage.Id, queryType: BotWidgetQueryType, data: Data) -> Signal<Data?, BotWidgetQueryError> {
            return self.requestBotWidgetQueryAnswer(messageId: messageId, data: data, queryType: queryType)
        }

        public func debugAddHoles() -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                transaction.addHolesEverywhere(peerNamespaces: [Namespaces.Peer.CloudUser, Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel], holeNamespace: Namespaces.Message.Cloud)
            }
            |> ignoreValues
        }
        
        public func debugResetTagHoles() -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                transaction.resetCustomTagHoles()
            }
            |> ignoreValues
        }
        
        public func debugReindexUnreadCounters() -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                transaction.reindexUnreadCounters()
            }
            |> ignoreValues
        }
        
        public func keepMessageCountersSyncrhonized(peerId: EnginePeer.Id, threadId: Int64) -> Signal<Never, NoError> {
            return managedSynchronizeMessageHistoryTagSummaries(postbox: self.account.postbox, network: self.account.network, stateManager: self.account.stateManager, peerId: peerId, threadId: threadId)
            |> ignoreValues
        }
        
        public func keepMessageCountersSyncrhonized(peerId: EnginePeer.Id) -> Signal<Never, NoError> {
            return managedSynchronizeMessageHistoryTagSummaries(postbox: self.account.postbox, network: self.account.network, stateManager: self.account.stateManager, peerId: peerId, threadId: nil)
            |> ignoreValues
        }
        
        func removeSyncrhonizeAutosaveItemOperations(indices: [Int32]) {
            let _ = (self.account.postbox.transaction { transaction -> Void in
                _internal_removeSyncrhonizeAutosaveItemOperations(transaction: transaction, indices: indices)
            }).start()
        }
        
        public func peerStoriesAreReady(id: EnginePeer.Id, minId: Int32) -> Signal<Bool, NoError> {
            return self.account.postbox.combinedView(keys: [
                PostboxViewKey.storyItems(peerId: id)
            ])
            |> map { views -> Bool in
                guard let view = views.views[PostboxViewKey.storyItems(peerId: id)] as? StoryItemsView else {
                    return false
                }
                return view.items.contains(where: { item in
                    return item.id >= minId
                })
            }
        }
        
        public func storySubscriptions(isHidden: Bool, tempKeepNewlyArchived: Bool = false) -> Signal<EngineStorySubscriptions, NoError> {
            return `deferred` { () -> Signal<EngineStorySubscriptions, NoError> in
                let debugTimerSignal: Signal<Bool, NoError>
#if DEBUG && false
                debugTimerSignal = Signal<Bool, NoError>.single(true)
                |> then(
                    Signal<Bool, NoError>.single(true)
                    |> delay(1.0, queue: .mainQueue())
                    |> then(
                        Signal<Bool, NoError>.single(false)
                        |> delay(1.0, queue: .mainQueue())
                    )
                    |> restart
                )
#else
                debugTimerSignal = .single(true)
#endif
                
                let previousIdList = Atomic<Set<PeerId>>(value: Set())
                
                let subscriptionsKey: PostboxStorySubscriptionsKey = isHidden ? .hidden : .filtered
                
                let basicPeerKey = PostboxViewKey.basicPeer(self.account.peerId)
                let storySubscriptionsKey = PostboxViewKey.storySubscriptions(key: subscriptionsKey)
                return combineLatest(debugTimerSignal |> distinctUntilChanged,
                self.account.postbox.combinedView(keys: [
                    basicPeerKey,
                    storySubscriptionsKey,
                    PostboxViewKey.storiesState(
                        key: .subscriptions(subscriptionsKey)
                    ),
                    PostboxViewKey.storiesState(
                        key: .local
                    )
                ]))
                |> mapToSignal { debugTimer, views -> Signal<EngineStorySubscriptions, NoError> in
                    guard let basicPeerView = views.views[basicPeerKey] as? BasicPeerView, let accountPeer = basicPeerView.peer else {
                        return .single(EngineStorySubscriptions(accountItem: nil, items: [], hasMoreToken: nil))
                    }
                    guard let storySubscriptionsView = views.views[storySubscriptionsKey] as? StorySubscriptionsView else {
                        return .single(EngineStorySubscriptions(accountItem: nil, items: [], hasMoreToken: nil))
                    }
                    guard let storiesStateView = views.views[PostboxViewKey.storiesState(key: .subscriptions(subscriptionsKey))] as? StoryStatesView else {
                        return .single(EngineStorySubscriptions(accountItem: nil, items: [], hasMoreToken: nil))
                    }
                    
                    var additionalDataKeys: [PostboxViewKey] = []
                    
                    additionalDataKeys.append(PostboxViewKey.storyItems(peerId: self.account.peerId))
                    additionalDataKeys.append(PostboxViewKey.storiesState(key: .peer(self.account.peerId)))
                    additionalDataKeys.append(PostboxViewKey.storiesState(key: .local))
                    
                    var subscriptionPeerIds = storySubscriptionsView.peerIds.filter { $0 != self.account.peerId }
                    if !debugTimer {
                        subscriptionPeerIds.removeAll()
                    }
                    
                    if tempKeepNewlyArchived {
                        let updatedList = previousIdList.modify { list in
                            var list = list
                            list.formUnion(subscriptionPeerIds)
                            return list
                        }
                        for id in updatedList {
                            if !subscriptionPeerIds.contains(id) {
                                subscriptionPeerIds.append(id)
                            }
                        }
                    }
                    
                    additionalDataKeys.append(contentsOf: subscriptionPeerIds.map { peerId -> PostboxViewKey in
                        return PostboxViewKey.storyItems(peerId: peerId)
                    })
                    additionalDataKeys.append(contentsOf: subscriptionPeerIds.map { peerId -> PostboxViewKey in
                        return PostboxViewKey.storiesState(key: .peer(peerId))
                    })
                    
                    var additionalPeerIds = subscriptionPeerIds
                    if let view = views.views[PostboxViewKey.storiesState(key: .local)] as? StoryStatesView, let localState = view.value?.get(Stories.LocalState.self) {
                        for item in localState.items {
                            if case let .peer(id) = item.target {
                                if !additionalPeerIds.contains(id) {
                                    additionalPeerIds.append(id)
                                }
                            }
                        }
                    }
                    
                    additionalDataKeys.append(contentsOf: additionalPeerIds.map { peerId -> PostboxViewKey in
                        return PostboxViewKey.basicPeer(peerId)
                    })
                    
                    return self.account.postbox.combinedView(keys: additionalDataKeys)
                    |> map { views -> EngineStorySubscriptions in
                        let _ = accountPeer
                        
                        var hasMoreToken: String?
                        if let subscriptionsState = storiesStateView.value?.get(Stories.SubscriptionsState.self) {
                            if subscriptionsState.hasMore {
                                hasMoreToken = subscriptionsState.opaqueState + "_\(subscriptionsState.refreshId)"
                            } else {
                                hasMoreToken = nil
                            }
                        } else {
                            hasMoreToken = ""
                        }
                        
                        var localState: Stories.LocalState?
                        if let view = views.views[PostboxViewKey.storiesState(key: .local)] as? StoryStatesView {
                            localState = view.value?.get(Stories.LocalState.self)
                        }
                        
                        var accountPendingItemCount = 0
                        if let localState = localState {
                            for item in localState.items {
                                if case .myStories = item.target {
                                    accountPendingItemCount += 1
                                }
                            }
                        }
                        
                        var accountItem: EngineStorySubscriptions.Item = EngineStorySubscriptions.Item(
                            peer: EnginePeer(accountPeer),
                            hasUnseen: false,
                            hasUnseenCloseFriends: false,
                            hasLiveItems: false,
                            hasPending: accountPendingItemCount != 0,
                            storyCount: accountPendingItemCount,
                            unseenCount: 0,
                            lastTimestamp: 0
                        )
                        
                        var items: [EngineStorySubscriptions.Item] = []
                        
                        do {
                            let peerId = self.account.peerId
                            
                            if let itemsView = views.views[PostboxViewKey.storyItems(peerId: peerId)] as? StoryItemsView, let stateView = views.views[PostboxViewKey.storiesState(key: .peer(peerId))] as? StoryStatesView {
                                if let lastEntry = itemsView.items.last?.value.get(Stories.StoredItem.self) {
                                    let peerState: Stories.PeerState? = stateView.value?.get(Stories.PeerState.self)
                                    var hasUnseen = false
                                    var hasUnseenCloseFriends = false
                                    var hasLiveItems = false
                                    var unseenCount = 0
                                    if let peerState {
                                        hasUnseen = peerState.maxReadId < lastEntry.id
                                        
                                        for item in itemsView.items {
                                            if item.id > peerState.maxReadId {
                                                unseenCount += 1
                                            }
                                            
                                            if case let .item(item) = item.value.get(Stories.StoredItem.self) {
                                                if item.id > peerState.maxReadId {
                                                    if item.isCloseFriends {
                                                        hasUnseenCloseFriends = true
                                                    }
                                                }
                                                if item.media is TelegramMediaLiveStream {
                                                    hasLiveItems = true
                                                }
                                            }
                                        }
                                    }
                                    
                                    let item = EngineStorySubscriptions.Item(
                                        peer: EnginePeer(accountPeer),
                                        hasUnseen: hasUnseen,
                                        hasUnseenCloseFriends: hasUnseenCloseFriends,
                                        hasLiveItems: hasLiveItems,
                                        hasPending: accountPendingItemCount != 0,
                                        storyCount: itemsView.items.count + accountPendingItemCount,
                                        unseenCount: unseenCount,
                                        lastTimestamp: lastEntry.timestamp
                                    )
                                    accountItem = item
                                }
                            }
                        }
                        
                        for peerId in subscriptionPeerIds {
                            guard let peerView = views.views[PostboxViewKey.basicPeer(peerId)] as? BasicPeerView else {
                                continue
                            }
                            guard let peer = peerView.peer else {
                                continue
                            }
                            
                            var isPeerHidden = false
                            if let user = peer as? TelegramUser {
                                isPeerHidden = user.storiesHidden ?? false
                            } else if let channel = peer as? TelegramChannel {
                                isPeerHidden = channel.storiesHidden ?? false
                            }
                            if isPeerHidden != isHidden {
                                continue
                            }
                            
                            guard let itemsView = views.views[PostboxViewKey.storyItems(peerId: peerId)] as? StoryItemsView else {
                                continue
                            }
                            guard let stateView = views.views[PostboxViewKey.storiesState(key: .peer(peerId))] as? StoryStatesView else {
                                continue
                            }
                            guard let lastEntry = itemsView.items.last?.value.get(Stories.StoredItem.self) else {
                                continue
                            }
                            
                            let peerState: Stories.PeerState? = stateView.value?.get(Stories.PeerState.self)
                            var hasUnseen = false
                            var hasUnseenCloseFriends = false
                            var hasLiveItems = false
                            var unseenCount = 0
                            if let peerState = peerState {
                                hasUnseen = peerState.maxReadId < lastEntry.id
                                
                                for item in itemsView.items {
                                    if case let .item(item) = item.value.get(Stories.StoredItem.self) {
                                        if item.id > peerState.maxReadId {
                                            unseenCount += 1
                                            if item.isCloseFriends {
                                                hasUnseenCloseFriends = true
                                            }
                                        }
                                        if item.media is TelegramMediaLiveStream {
                                            hasLiveItems = true
                                        }
                                    }
                                }
                            }
                            var maxPendingTimestamp: Int32?
                            if let localState = localState {
                                for item in localState.items {
                                    if case .peer(peerId) = item.target {
                                        if let maxPendingTimestampValue = maxPendingTimestamp {
                                            maxPendingTimestamp = max(maxPendingTimestampValue, item.timestamp)
                                        } else {
                                            maxPendingTimestamp = item.timestamp
                                        }
                                    }
                                }
                            }
                            
                            var lastItemTimestamp = lastEntry.timestamp
                            if let maxPendingTimestamp = maxPendingTimestamp, maxPendingTimestamp > lastItemTimestamp {
                                lastItemTimestamp = maxPendingTimestamp
                            }
                            let item = EngineStorySubscriptions.Item(
                                peer: EnginePeer(peer),
                                hasUnseen: hasUnseen,
                                hasUnseenCloseFriends: hasUnseenCloseFriends,
                                hasLiveItems: hasLiveItems,
                                hasPending: maxPendingTimestamp != nil,
                                storyCount: itemsView.items.count,
                                unseenCount: unseenCount,
                                lastTimestamp: lastItemTimestamp
                            )
                            
                            if peerId == accountPeer.id {
                                accountItem = item
                            } else {
                                items.append(item)
                            }
                        }
                        
                        if let localState = localState {
                            for item in localState.items {
                                if case let .peer(peerId) = item.target, !items.contains(where: { $0.peer.id == peerId }) {
                                    guard let peerView = views.views[PostboxViewKey.basicPeer(peerId)] as? BasicPeerView else {
                                        continue
                                    }
                                    guard let peer = peerView.peer else {
                                        continue
                                    }
                                    
                                    var isPeerHidden = false
                                    if let user = peer as? TelegramUser {
                                        isPeerHidden = user.storiesHidden ?? false
                                    } else if let channel = peer as? TelegramChannel {
                                        isPeerHidden = channel.storiesHidden ?? false
                                    }
                                    if isPeerHidden != isHidden {
                                        continue
                                    }
                                    
                                    let item = EngineStorySubscriptions.Item(
                                        peer: EnginePeer(peer),
                                        hasUnseen: false,
                                        hasUnseenCloseFriends: false,
                                        hasLiveItems: false,
                                        hasPending: true,
                                        storyCount: 0,
                                        unseenCount: 0,
                                        lastTimestamp: 0
                                    )
                                    items.append(item)
                                }
                            }
                        }
                        
                        items.sort(by: { lhs, rhs in
                            let lhsUnseenOrPending = lhs.hasUnseen || lhs.hasLiveItems || lhs.hasPending
                            let rhsUnseenOrPending = rhs.hasUnseen || rhs.hasLiveItems || rhs.hasPending
                            
                            if lhsUnseenOrPending != rhsUnseenOrPending {
                                if lhsUnseenOrPending {
                                    return true
                                } else {
                                    return false
                                }
                            }
                            if lhs.peer.isService != rhs.peer.isService {
                                if lhs.peer.isService {
                                    return true
                                } else {
                                    return false
                                }
                            }
                            if lhs.peer.isPremium != rhs.peer.isPremium {
                                if lhs.peer.isPremium {
                                    return true
                                } else {
                                    return false
                                }
                            }
                            if lhs.lastTimestamp != rhs.lastTimestamp {
                                return lhs.lastTimestamp > rhs.lastTimestamp
                            }
                            return lhs.peer.id < rhs.peer.id
                        })
                        
                        if !isHidden {
                            assert(true)
                        }
                        
                        return EngineStorySubscriptions(accountItem: accountItem, items: items, hasMoreToken: hasMoreToken)
                    }
                }
            }
        }
        
        public func preloadStorySubscriptions(isHidden: Bool, preferHighQuality: Signal<Bool, NoError>) -> Signal<[EngineMedia.Id: StoryPreloadInfo], NoError> {
            let basicPeerKey = PostboxViewKey.basicPeer(self.account.peerId)
            let subscriptionsKey: PostboxStorySubscriptionsKey = isHidden ? .hidden : .filtered
            let storySubscriptionsKey = PostboxViewKey.storySubscriptions(key: subscriptionsKey)
            return combineLatest(
                self.account.postbox.combinedView(keys: [
                    basicPeerKey,
                    storySubscriptionsKey,
                    PostboxViewKey.storiesState(key: .subscriptions(subscriptionsKey))
                ]),
                preferHighQuality
            )
            |> mapToSignal { views, preferHighQuality -> Signal<[EngineMedia.Id: StoryPreloadInfo], NoError> in
                guard let basicPeerView = views.views[basicPeerKey] as? BasicPeerView, let accountPeer = basicPeerView.peer else {
                    return .single([:])
                }
                guard let storySubscriptionsView = views.views[storySubscriptionsKey] as? StorySubscriptionsView else {
                    return .single([:])
                }
                guard let storiesStateView = views.views[PostboxViewKey.storiesState(key: .subscriptions(subscriptionsKey))] as? StoryStatesView else {
                    return .single([:])
                }
                
                var additionalDataKeys: [PostboxViewKey] = []
                additionalDataKeys.append(contentsOf: storySubscriptionsView.peerIds.map { peerId -> PostboxViewKey in
                    return PostboxViewKey.storyItems(peerId: peerId)
                })
                additionalDataKeys.append(contentsOf: storySubscriptionsView.peerIds.map { peerId -> PostboxViewKey in
                    return PostboxViewKey.storiesState(key: .peer(peerId))
                })
                additionalDataKeys.append(contentsOf: storySubscriptionsView.peerIds.map { peerId -> PostboxViewKey in
                    return PostboxViewKey.basicPeer(peerId)
                })
                
                return self.account.postbox.combinedView(keys: additionalDataKeys)
                |> map { views -> [EngineMedia.Id: StoryPreloadInfo] in
                    let _ = accountPeer
                    let _ = storiesStateView
                    
                    var sortedItems: [(peer: Peer, item: Stories.Item, hasUnseenOrLive: Bool, lastTimestamp: Int32)] = []
                    
                    for peerId in storySubscriptionsView.peerIds {
                        guard let peerView = views.views[PostboxViewKey.basicPeer(peerId)] as? BasicPeerView else {
                            continue
                        }
                        guard let peer = peerView.peer else {
                            continue
                        }
                        guard let itemsView = views.views[PostboxViewKey.storyItems(peerId: peerId)] as? StoryItemsView else {
                            continue
                        }
                        guard let stateView = views.views[PostboxViewKey.storiesState(key: .peer(peerId))] as? StoryStatesView else {
                            continue
                        }
                        
                        var nextItem: Stories.StoredItem? = itemsView.items.first?.value.get(Stories.StoredItem.self)
                        let lastTimestamp = itemsView.items.last?.value.get(Stories.StoredItem.self)?.timestamp
                        
                        let peerState: Stories.PeerState? = stateView.value?.get(Stories.PeerState.self)
                        var hasUnseenOrLive = false
                        if let peerState = peerState {
                            if let item = itemsView.items.first(where: { $0.id > peerState.maxReadId || $0.isLiveStream }) {
                                hasUnseenOrLive = true
                                nextItem = item.value.get(Stories.StoredItem.self)
                            }
                        }
                        
                        if let nextItem = nextItem, case let .item(item) = nextItem, let lastTimestamp = lastTimestamp {
                            sortedItems.append((peer, item, hasUnseenOrLive, lastTimestamp))
                        }
                    }
                    
                    sortedItems.sort(by: { lhs, rhs in
                        if lhs.hasUnseenOrLive != rhs.hasUnseenOrLive {
                            if lhs.hasUnseenOrLive {
                                return true
                            } else {
                                return false
                            }
                        }
                        if EnginePeer(lhs.peer).isService != EnginePeer(rhs.peer).isService {
                            if EnginePeer(lhs.peer).isService {
                                return true
                            } else {
                                return false
                            }
                        }
                        if lhs.peer.isPremium != rhs.peer.isPremium {
                            if lhs.peer.isPremium {
                                return true
                            } else {
                                return false
                            }
                        }
                        if lhs.lastTimestamp != rhs.lastTimestamp {
                            return lhs.lastTimestamp > rhs.lastTimestamp
                        }
                        return lhs.peer.id < rhs.peer.id
                    })
                    
                    var nextPriority: Int = 0
                    var resultResources: [EngineMedia.Id: StoryPreloadInfo] = [:]
                    
                    for itemAndPeer in sortedItems.prefix(10) {
                        guard let peerReference = PeerReference(itemAndPeer.peer) else {
                            continue
                        }
                        guard let media = itemAndPeer.item.media, let mediaId = media.id else {
                            continue
                        }
                        var reactions: [MessageReaction.Reaction] = []
                        for mediaArea in itemAndPeer.item.mediaAreas {
                            if case let .reaction(_, reaction, _) = mediaArea {
                                if !reactions.contains(reaction) {
                                    reactions.append(reaction)
                                }
                            }
                        }
                        
                        var selectedMedia: EngineMedia
                        if let alternativeMediaValue = itemAndPeer.item.alternativeMediaList.first.flatMap(EngineMedia.init), (!preferHighQuality && !itemAndPeer.item.isMy) {
                            selectedMedia = alternativeMediaValue
                        } else {
                            selectedMedia = EngineMedia(media)
                        }
                        
                        resultResources[mediaId] = StoryPreloadInfo(
                            peer: peerReference,
                            storyId: itemAndPeer.item.id,
                            media: selectedMedia,
                            reactions: reactions,
                            priority: .top(position: nextPriority)
                        )
                        nextPriority += 1
                    }
                    
                    return resultResources
                }
            }
        }
        
        public func refreshStories(peerId: EnginePeer.Id, ids: [Int32]) -> Signal<Never, NoError> {
            return _internal_refreshStories(account: self.account, peerId: peerId, ids: ids)
        }
        
        public func pollAndGetLiveStory(peerId: EnginePeer.Id) -> Signal<Int32?, NoError> {
            return _internal_pollAndGetLiveStory(account: self.account, peerId: peerId)
        }
        
        public func refreshStoryViews(peerId: EnginePeer.Id, ids: [Int32]) -> Signal<Never, NoError> {
            if peerId != self.account.peerId && peerId.namespace != Namespaces.Peer.CloudChannel {
                return .complete()
            }
            
            var seenIds = Set<Int32>()
            let ids = ids.filter { $0 > 0 && seenIds.insert($0).inserted }
            guard !ids.isEmpty else { return .complete() }

            let account = self.account
            return Signal { subscriber in
                let lifecycle = Atomic<(cancelled: Bool, committed: Bool)>(value: (false, false))
                let request = account.storyViewRefreshContext.begin(peerId: peerId, ids: ids)
                let disposable = (_internal_getStoryViews(account: account, peerId: peerId, ids: ids)
                |> mapToSignal { views -> Signal<Never, NoError> in
                    guard !views.isEmpty else { return .complete() }
                    return account.postbox.transaction { transaction -> [Int32: Stories.Item.Views] in
                        var canCommit = false
                        _ = lifecycle.modify { state in
                            guard !state.cancelled else { return state }
                            canCommit = true
                            return (false, true)
                        }
                        guard canCommit else { return [:] }
                        let eligible = views.filter {
                            let storyId = StoryId(peerId: peerId, id: $0.key)
                            guard !account.storyReactionContext.isPending(storyId) else {
                                if account.storyViewRefreshContext.contains(peerId: peerId, id: $0.key, request: request) { account.storyReactionContext.requireRefresh(for: storyId) }
                                return false
                            }
                            guard !account.stateManager.storyStarsInFlight.contains(storyId) else {
                                account.stateManager.storyStarsInFlight.requireRefresh(storyId)
                                return false
                            }
                            return true
                        }
                        let accepted = account.storyViewRefreshContext.take(eligible, for: request)
                        var snapshots: [Int32: StoryRefreshSnapshot] = [:]
                        for id in accepted.keys where account.storyRefreshContext.isPending(StoryId(peerId: peerId, id: id)) {
                            snapshots[id] = StoryRefreshSnapshot(transaction: transaction, peerId: peerId, id: id)
                        }
                        _internal_applyStoryViews(transaction: transaction, peerId: peerId, views: accepted)
                        for (id, value) in accepted {
                            if let previous = snapshots[id] {
                                account.storyRefreshContext.advance(peerId: peerId, id: id, from: previous, to: StoryRefreshSnapshot(transaction: transaction, peerId: peerId, id: id), views: value)
                            }
                        }
                        return accepted
                    }
                    |> beforeNext { accepted in
                        if !accepted.isEmpty {
                            account.stateManager.injectStoryUpdates(updates: [.updateViews(peerId: peerId, views: accepted)])
                        }
                    }
                    |> ignoreValues
                }).start(completed: {
                    account.storyViewRefreshContext.finish(request)
                    subscriber.putCompletion()
                })
                return ActionDisposable {
                    var committed = false
                    _ = lifecycle.modify { state in
                        committed = state.committed
                        return (true, state.committed)
                    }
                    account.storyViewRefreshContext.finish(request)
                    if !committed { disposable.dispose() }
                }
            }
        }
        
        public func uploadStory(target: Stories.PendingTarget, media: EngineStoryInputMedia, mediaAreas: [MediaArea], text: String, entities: [MessageTextEntity], pin: Bool, privacy: EngineStoryPrivacy, isForwardingDisabled: Bool, period: Int, randomId: Int64, forwardInfo: Stories.PendingForwardInfo?, folders: [Int64],  music: TelegramMediaFile?, uploadInfo: StoryUploadInfo? = nil, price: Int64?) -> Signal<Int32, NoError> {
            return _internal_uploadStory(account: self.account, target: target, media: media, mediaAreas: mediaAreas, text: text, entities: entities, pin: pin, privacy: privacy, isForwardingDisabled: isForwardingDisabled, period: period, randomId: randomId, forwardInfo: forwardInfo, folders: folders, music: music, uploadInfo: uploadInfo, price: price)
        }
        
        public func beginStoryLivestream(peerId: EnginePeer.Id, rtmp: Bool, privacy: EngineStoryPrivacy, isForwardingDisabled: Bool, messagesEnabled: Bool, sendPaidMessageStars: Int64?) -> Signal<EngineStoryItem?, NoError> {
            return _internal_beginStoryLivestream(account: self.account, peerId: peerId, rtmp: rtmp, privacy: privacy, isForwardingDisabled: isForwardingDisabled, messagesEnabled: messagesEnabled, sendPaidMessageStars: sendPaidMessageStars)
        }
        
        public func allStoriesUploadEvents() -> Signal<(Int32, Int32), NoError> {
            guard let pendingStoryManager = self.account.pendingStoryManager else {
                return .complete()
            }
            return pendingStoryManager.allStoriesUploadEvents()
        }
        
        public func lookUpPendingStoryIdMapping(peerId: EnginePeer.Id, stableId: Int32) -> Int32? {
            return self.account.pendingStoryManager?.lookUpPendingStoryIdMapping(peerId: peerId, stableId: stableId)
        }
        
        public func allStoriesUploadProgress() -> Signal<[EnginePeer.Id: Float], NoError> {
            guard let pendingStoryManager = self.account.pendingStoryManager else {
                return .single([:])
            }
            return pendingStoryManager.allStoriesUploadProgress
        }
        
        public func pendingStoryUploads() -> Signal<[Int32: Float], NoError> {
            guard let pendingStoryManager = self.account.pendingStoryManager else {
                return .single([:])
            }
            return pendingStoryManager.pendingStoryUploads
        }
        
        public func pendingStoryUploadStatuses() -> Signal<[Int32: PendingStoryUploadStatus], NoError> {
            guard let pendingStoryManager = self.account.pendingStoryManager else {
                return .single([:])
            }
            return pendingStoryManager.pendingStoryUploadStatuses
        }
        
        public func storyUploadProgress(stableId: Int32) -> Signal<Float, NoError> {
            guard let pendingStoryManager = self.account.pendingStoryManager else {
                return .single(0.0)
            }
            return pendingStoryManager.storyUploadProgress(stableId: stableId)
        }
        
        public func cancelStoryUpload(stableId: Int32) {
            _internal_cancelStoryUpload(account: self.account, stableId: stableId)
        }
        
        public func editStory(peerId: EnginePeer.Id, id: Int32, media: EngineStoryInputMedia?, mediaAreas: [MediaArea]?, text: String?, entities: [MessageTextEntity]?, privacy: EngineStoryPrivacy?) -> Signal<StoryUploadResult, NoError> {
            return _internal_editStory(account: self.account, peerId: peerId, id: id, media: media, mediaAreas: mediaAreas, text: text, entities: entities, privacy: privacy)
        }
        
        /// The paid stories the server refused; each stays until it is removed.
        public func refusedPaidStories() -> Signal<[Stories.RefusedItem], NoError> {
            return _internal_refusedPaidStories(account: self.account)
        }
        
        public func removeRefusedPaidStory(stableId: Int32) -> Signal<Never, NoError> {
            return _internal_removeRefusedPaidStory(account: self.account, stableId: stableId)
        }
        
        public func editStoryPrivacy(id: Int32, privacy: EngineStoryPrivacy) -> Signal<Never, EditStoryPrivacyError> {
            return _internal_editStoryPrivacy(account: self.account, id: id, privacy: privacy)
        }
        
        public func checkStoriesUploadAvailability(target: Stories.PendingTarget) -> Signal<StoriesUploadAvailability, NoError> {
            return _internal_checkStoriesUploadAvailability(account: self.account, target: target)
        }
        
        public func deleteStories(peerId: EnginePeer.Id, ids: [Int32]) -> Signal<Never, DeleteStoriesError> {
            return _internal_deleteStories(account: self.account, peerId: peerId, ids: ids)
        }
        
        public func markStoryAsSeen(peerId: EnginePeer.Id, id: Int32, asPinned: Bool) -> Signal<Never, NoError> {
            return _internal_markStoryAsSeen(account: self.account, peerId: peerId, id: id, asPinned: asPinned)
        }
        
        public func updateStoriesArePinned(peerId: EnginePeer.Id, ids: [Int32: EngineStoryItem], isPinned: Bool) -> Signal<Never, UpdateStoriesArePinnedError> {
            return _internal_updateStoriesArePinned(account: self.account, peerId: peerId, ids: ids, isPinned: isPinned)
        }
        
        public func updatePinnedToTopStories(peerId: EnginePeer.Id, ids: [Int32]) -> Signal<Never, UpdatePinnedToTopStoriesError> {
            return _internal_updatePinnedToTopStories(account: self.account, peerId: peerId, ids: ids)
        }
        
        public func storyViewList(peerId: EnginePeer.Id, id: Int32, views: EngineStoryItem.Views, listMode: EngineStoryViewListContext.ListMode, sortMode: EngineStoryViewListContext.SortMode, searchQuery: String? = nil, parentSource: EngineStoryViewListContext? = nil) -> EngineStoryViewListContext {
            return EngineStoryViewListContext(account: self.account, peerId: peerId, storyId: id, views: views, listMode: listMode, sortMode: sortMode, searchQuery: searchQuery, parentSource: parentSource)
        }
        
        public func exportStoryLink(peerId: EnginePeer.Id, id: Int32) -> Signal<String?, NoError> {
            return _internal_exportStoryLink(account: self.account, peerId: peerId, id: id)
        }
        
        /// Turns Stealth Mode on for free. Completes only when the server says that it is on.
        public func enableStoryStealthMode() -> Signal<Never, StoryStealthModeError> {
            return _internal_enableStoryStealthMode(postbox: self.account.postbox, network: self.account.network, stateManager: self.account.stateManager)
        }

        /// Buys more minutes for `stars`, or joins the purchase that is running. It goes on when the signal is dropped.
        public func buyStoryStealthMode(stars: Int64) -> Signal<Never, StoryStealthModeError> {
            return self.account.storyStealthPurchase.buy(stars: stars)
        }

        /// The answer to the purchase that is running: an error, or nil for a success. Completes at once when none runs.
        public func runningStoryStealthModePurchase() -> Signal<StoryStealthModeError?, NoError> {
            return self.account.storyStealthPurchase.running()
        }
        
        public func setStoryReaction(peerId: EnginePeer.Id, id: Int32, reaction: MessageReaction.Reaction?) -> Signal<Never, NoError> {
            return _internal_setStoryReaction(account: self.account, peerId: peerId, id: id, reaction: reaction)
        }
        
        public func setStoryReaction(peerId: EnginePeer.Id, id: Int32, reaction: MessageReaction.Reaction?, previousReaction: MessageReaction.Reaction?) -> Signal<Never, NoError> {
            return _internal_setStoryReaction(account: self.account, peerId: peerId, id: id, reaction: reaction, knownPreviousReaction: .some(previousReaction))
        }

        /// Gives Stars to a story. They are sent a few seconds after the last ones, and until then `undoStoryStars` takes
        /// them back. Returns how many were added, fewer than `count` at the most one request can send. `privacy` is nil
        /// unless the viewer chose one. Main queue, as the calls below.
        public func addStoryStars(peerId: EnginePeer.Id, id: Int32, count: Int, privacy: TelegramPaidReactionPrivacy?) -> Int {
            return Int(self.account.storyStarsContext.add(StoryId(peerId: peerId, id: id), count: Int32(clamping: count), privacy: privacy))
        }
        
        /// Returns false when there is nothing to take back: the Stars are being sent, or were sent.
        public func undoStoryStars(peerId: EnginePeer.Id, id: Int32) -> Bool {
            return self.account.storyStarsContext.undo(StoryId(peerId: peerId, id: id))
        }
        
        /// Sends the story's Stars now.
        public func commitStoryStars(peerId: EnginePeer.Id, id: Int32) {
            self.account.storyStarsContext.commit(StoryId(peerId: peerId, id: id))
        }
        
        /// Sends every story's Stars now; completes when nothing is being sent.
        public func commitAllStoryStars() -> Signal<Never, NoError> {
            return self.account.storyStarsContext.commitAll()
        }
        
        /// The Stars the story's counts do not have yet; nil until some were given.
        public func pendingStoryStars(peerId: EnginePeer.Id, id: Int32) -> Signal<PendingStoryStars?, NoError> {
            return self.account.storyStarsContext.pending(StoryId(peerId: peerId, id: id))
        }
        
        /// The stories whose Stars the server refused.
        public func storyStarsFailures() -> Signal<EngineStoryId, NoError> {
            return self.account.storyStarsContext.failures
        }
        
        /// Changes whose name this account's Stars to the story show, and makes that the default. `hasSent`: the story
        /// already has Stars from this account. Main queue.
        public func updateStoryStarsPrivacy(peerId: EnginePeer.Id, id: Int32, privacy: TelegramPaidReactionPrivacy, hasSent: Bool) -> Signal<Never, NoError> {
            return self.account.storyStarsContext.updatePrivacy(StoryId(peerId: peerId, id: id), privacy, hasSent: hasSent)
        }
        
        /// The stories this account paid for whose media is still on its way. They are not for sale again.
        public func storiesAwaitingUnlock() -> Signal<Set<EngineStoryId>, NoError> {
            return self.account.storyPurchaseContext.awaiting
        }
        
        public func getStory(peerId: EnginePeer.Id, id: Int32) -> Signal<EngineStoryItem?, NoError> {
            return _internal_getStoryById(accountPeerId: self.account.peerId, postbox: self.account.postbox, network: self.account.network, peerId: peerId, id: id)
        }
        
        /// The stories a list of Star transactions names. Main queue.
        public func transactionStories() -> TransactionStoriesContext {
            return TransactionStoriesContext(queue: .mainQueue(), accountPeerId: self.account.peerId, postbox: self.account.postbox, network: self.account.network)
        }
        
        public func deleteBotPreviews(peerId: EnginePeer.Id, language: String?, media: [Media]) -> Signal<Never, NoError> {
            return _internal_deleteBotPreviews(account: self.account, peerId: peerId, language: language, media: media)
        }
        
        public func deleteBotPreviewsLanguage(peerId: EnginePeer.Id, language: String, media: [Media]) -> Signal<Never, NoError> {
            return _internal_deleteBotPreviewsLanguage(account: self.account, peerId: peerId, language: language, media: media)
        }
        
        public func synchronouslyIsMessageDeletedInteractively(ids: [EngineMessage.Id]) -> [EngineMessage.Id] {
            return self.account.stateManager.synchronouslyIsMessageDeletedInteractively(ids: ids)
        }
        
        public func synchronouslyIsMessageDeletedRemotely(ids: [EngineMessage.Id]) -> [EngineMessage.Id] {
            return self.account.stateManager.synchronouslyIsMessageDeletedRemotely(ids: ids)
        }
        
        public func synchronouslyLookupCorrelationId(correlationId: Int64) -> EngineMessage.Id? {
            return self.account.pendingMessageManager.synchronouslyLookupCorrelationId(correlationId: correlationId)
        }
        
        public func savedMessagesPeerListHead() -> Signal<EnginePeer.Id?, NoError> {
            return self.account.postbox.combinedView(keys: [.savedMessagesIndex(peerId: self.account.peerId)])
            |> map { views -> EnginePeer.Id? in
                //TODO:api optimize
                guard let view = views.views[.savedMessagesIndex(peerId: self.account.peerId)] as? MessageHistorySavedMessagesIndexView else {
                    return nil
                }
                if view.isLoading {
                    return nil
                } else {
                    return view.items.first?.peer?.id
                }
            }
        }
        
        public func savedMessagesHasPeersOtherThanSaved() -> Signal<Bool, NoError> {
            return self.account.postbox.combinedView(keys: [.savedMessagesIndex(peerId: self.account.peerId)])
            |> map { views -> Bool in
                //TODO:api optimize
                guard let view = views.views[.savedMessagesIndex(peerId: self.account.peerId)] as? MessageHistorySavedMessagesIndexView else {
                    return false
                }
                if view.isLoading {
                    return false
                } else {
                    return view.items.contains(where: { $0.peer?.id != self.account.peerId })
                }
            }
        }
        
        public func savedMessagesPeersStats() -> Signal<Int?, NoError> {
            return self.account.postbox.combinedView(keys: [.savedMessagesStats(peerId: self.account.peerId)])
            |> map { views -> Int? in
                guard let view = views.views[.savedMessagesStats(peerId: self.account.peerId)] as? MessageHistorySavedMessagesStatsView else {
                    return nil
                }
                if view.isLoading {
                    return nil
                } else {
                    return view.count
                }
            }
        }
        
        public func searchLocalSavedMessagesPeers(peerId: EnginePeer.Id, query: String, indexNameMapping: [EnginePeer.Id: [PeerIndexNameRepresentation]]) -> Signal<[EnginePeer], NoError> {
            return _internal_searchLocalSavedMessagesPeers(account: self.account, peerId: peerId, query: query, indexNameMapping: indexNameMapping)
        }
        
        public func internalReindexSavedMessagesCustomTagsIfNeeded(threadId: Int64?, tag: MemoryBuffer) {
            let _ = self.account.postbox.transaction({ transaction in
                transaction.reindexSavedMessagesCustomTagsWithTagsIfNeeded(peerId: self.account.peerId, threadId: threadId, tag: tag)
            }).startStandalone()
        }
        
        public func reportAdMessage(opaqueId: Data, option: Data?) -> Signal<ReportAdMessageResult, ReportAdMessageError> {
            return _internal_reportAdMessage(account: self.account, opaqueId: opaqueId, option: option)
        }
        
        public func reportContent(subject: ReportContentSubject, option: Data?, message: String?) -> Signal<ReportContentResult, ReportContentError> {
            return _internal_reportContent(account: self.account, subject: subject, option: option, message: message)
        }
        
        public func updateExtendedMedia(messageIds: [EngineMessage.Id]) -> Signal<Never, NoError> {
            return _internal_updateExtendedMedia(account: self.account, messageIds: messageIds)
        }
        
        public func markAdAction(opaqueId: Data, media: Bool, fullscreen: Bool) {
            _internal_markAdAction(account: self.account, opaqueId: opaqueId, media: media, fullscreen: fullscreen)
        }
        
        public func markAdAsSeen(opaqueId: Data) {
            _internal_markAdAsSeen(account: self.account, opaqueId: opaqueId)
        }
        
        public func getAllLocalChannels(count: Int) -> Signal<[EnginePeer.Id], NoError> {
            return self.account.postbox.transaction { transaction -> [EnginePeer.Id] in
                var result: [EnginePeer.Id] = []
                
                var peerIds = Set<PeerId>()
                for id in transaction.chatListGetAllPeerIds(groupId: .root) {
                    if peerIds.contains(id) {
                        continue
                    }
                    peerIds.insert(id)
                    result.append(id)
                }
                for id in transaction.chatListGetAllPeerIds(groupId: Namespaces.PeerGroup.archive) {
                    if peerIds.contains(id) {
                        continue
                    }
                    peerIds.insert(id)
                    result.append(id)
                }
                
                var filteredResult: [PeerId] = []
                for id in result {
                    if id.namespace != Namespaces.Peer.CloudChannel {
                        continue
                    }
                    guard let peer = transaction.getPeer(id) else {
                        continue
                    }
                    guard let channel = peer as? TelegramChannel, case .broadcast = channel.info else {
                        continue
                    }
                    filteredResult.append(id)
                    
                    if filteredResult.count >= count {
                        break
                    }
                }
                
                return filteredResult
            }
        }
        
        public func requestMessageAuthor(id: EngineMessage.Id) -> Signal<EnginePeer?, NoError> {
            return _internal_requestMessageAuthor(account: self.account, id: id)
        }
        
        public enum MonoforumSuggestedPostAction {
            case approve(timestamp: Int32?)
            case reject(comment: String?)
        }
        
        public func monoforumPerformSuggestedPostAction(id: EngineMessage.Id, action: MonoforumSuggestedPostAction) -> Signal<Never, NoError> {
            return _internal_monoforumPerformSuggestedPostAction(account: self.account, id: id, action: action)
        }
        
        public func refreshGlobalPostSearchState() -> Signal<Never, NoError> {
            return _internal_refreshGlobalPostSearchState(account: self.account)
        }
        
        public func groupCallMessages(appConfig: AppConfiguration, callId: Int64, reference: InternalGroupCallReference, e2eContext: ConferenceCallE2EContext?, messageLifetime: Int32, isLiveStream: Bool) -> GroupCallMessagesContext {
            return GroupCallMessagesContext(account: self.account, appConfig: appConfig, callId: callId, reference: reference, e2eContext: e2eContext, messageLifetime: messageLifetime, isLiveStream: isLiveStream)
        }
        
        /// `via`: a forward of a post of `peerId` in the chat it was read in, for the channel's peer when its access hash
        /// is missing (`inputPeerChannelFromMessage`, reads.md §6).
        public func reportPeerReadMetrics(peerId: EnginePeer.Id, via: EngineMessage.Id? = nil, metrics: [TelegramMessageReadMetric]) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Api.InputPeer? in
                return transaction.getPeer(peerId).flatMap { apiInputPeer($0, sourceMessageId: via, transaction: transaction) }
            }
            |> mapToSignal { inputPeer -> Signal<Never, NoError> in
                guard let inputPeer else {
                    return .complete()
                }
                // event_time in server time (events.md D14).
                let offset = feedTimeOffset(self.account.network)
                let metrics = metrics.map { metric -> TelegramMessageReadMetric in
                    var metric = metric
                    metric.eventTime = metric.eventTime.map { $0 &+ offset }
                    return metric
                }
                for metric in metrics {
                    Logger.shared.log("ReadMetrics", metric.logDescription)
                }
                // A read is sent at most once (reads.md §5): no resend on a flood wait or a server error. At most 100 per
                // call, the rest in the next calls one after another: the server refuses a larger call whole (its flood
                // limits count reads, 600 a minute and 1500 in five minutes).
                var signal: Signal<Never, NoError> = .complete()
                for start in stride(from: 0, to: metrics.count, by: readMetricsPerCall) {
                    signal = signal |> then(requestPeerReadMetrics(peer: inputPeer, metrics: Array(metrics[start ..< min(start + readMetricsPerCall, metrics.count)]), request: { request in
                        self.account.network.request(request, automaticFloodWait: false, failOnServerErrors: true)
                    }))
                }
                return signal
            }
        }
        
        public func reportMusicListened(file: FileMediaReference, duration: Int) -> Signal<Never, NoError> {
            guard let resource = file.media.resource as? CloudDocumentMediaResource, let reference = file.resourceReference(file.media.resource) as? TelegramCloudMediaResourceWithFileReference else {
                return .complete()
            }
            return self.account.network.request(Api.functions.messages.reportMusicListen(id: .inputDocument(Api.InputDocument.Cons_inputDocument(
                id: resource.fileId,
                accessHash: resource.accessHash,
                fileReference: Buffer(data: reference.fileReference ?? Data())
            )), listenedDuration: Int32(clamping: duration)))
            |> `catch` { _ -> Signal<Api.Bool, NoError> in
                return .single(.boolFalse)
            }
            |> ignoreValues
        }
        
        public func composeAIMessageStyles() -> Signal<[TelegramComposeAIMessageMode.CloudStyle], NoError> {
            return _internal_cachedCloudAITextStyles(postbox: self.account.postbox)
            |> map { value in
                // The "voice" tone cleans up a dictated transcript. It is applied implicitly and is not a style to pick.
                return (value?.items ?? []).filter { $0.reference != .standard("voice") }
            }
        }
        
        public func requestAIMessageStyle(slug: String) -> Signal<(style: TelegramComposeAIMessageMode.CloudStyle, initialPreview: AIMessageStylePreview?)?, NoError> {
            return _internal_requestAIMessageStyle(account: self.account, slug: slug)
        }
        
        public func installAIMessageStyle(style: TelegramComposeAIMessageMode.CloudStyle.Custom) -> Signal<Never, InstallAIMessageStyleError> {
            return _internal_installAIMessageStyle(account: self.account, style: style)
        }
        
        public func composeAIMessage(text: ComposedRichMessage, mode: TelegramComposeAIMessageMode) -> Signal<TelegramAIComposeMessageResult, TelegramAIComposeMessageError> {
            return _internal_composeAIMessage(account: self.account, text: text, mode: mode)
        }
        
        public func requestAIMessageStylePreview(reference: TelegramComposeAIMessageMode.CloudStyle.Reference, index: Int) -> Signal<AIMessageStylePreview?, NoError> {
            return _internal_requestAIMessageStylePreview(account: self.account, reference: reference, index: index)
        }
        
        public func requestMiniAppButton(peerId: EnginePeer.Id, requestId: String) -> Signal<ReplyMarkupButton?, NoError> {
            let account = self.account
            return self.account.postbox.transaction { transaction -> Api.InputUser? in
                return transaction.getPeer(peerId).flatMap(apiInputUser)
            }
            |> mapToSignal { inputUser -> Signal<ReplyMarkupButton?, NoError> in
                guard let inputUser else {
                    return .single(nil)
                }
                return account.network.request(Api.functions.bots.getRequestedWebViewButton(bot: inputUser, webappReqId: requestId))
                |> map { result -> ReplyMarkupButton in
                    return ReplyMarkupButton(apiButton: result)
                }
                |> map(Optional.init)
                |> `catch` { _ -> Signal<ReplyMarkupButton?, NoError> in
                    return .single(nil)
                }
            }
        }
        
        public func prepareScheduledRichText(_ messages: [Message]) -> Signal<Void, NoError> {
            let requests = messages.compactMap { message -> Signal<RichTextMessageAttribute?, NoError>? in
                guard message.id.namespace == Namespaces.Message.ScheduledCloud,
                      let rich = message.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute,
                      !(rich.fullInstantPage ?? rich.instantPage).isComplete else { return nil }
                return self.requestFullRichText(id: message.id, scheduled: message)
            }
            return requests.isEmpty ? .single(()) : combineLatest(requests) |> map { _ in () }
        }

        public func requestFullRichText(id: EngineMessage.Id) -> Signal<RichTextMessageAttribute?, NoError> {
            return self.requestFullRichText(id: id, scheduled: nil)
        }

        private func requestFullRichText(id: EngineMessage.Id, scheduled: Message?) -> Signal<RichTextMessageAttribute?, NoError> {
            let account = self.account
            return self.account.postbox.transaction { transaction -> Api.InputPeer? in
                return transaction.getPeer(id.peerId).flatMap(apiInputPeer)
            }
            |> mapToSignal { inputPeer -> Signal<RichTextMessageAttribute?, NoError> in
                guard let inputPeer else {
                    return .single(nil)
                }
                if id.namespace != (scheduled == nil ? Namespaces.Message.Cloud : Namespaces.Message.ScheduledCloud) {
                    return .single(nil)
                }
                return account.network.request(Api.functions.messages.getRichMessage(peer: inputPeer, id: id.id))
                |> map(Optional.init)
                |> `catch` { _ -> Signal<Api.messages.Messages?, NoError> in
                    return .single(nil)
                }
                |> mapToSignal { result -> Signal<RichTextMessageAttribute?, NoError> in
                    guard let result else {
                        return .single(nil)
                    }
                    
                    let receivedMessages: [Api.Message]
                    let users: [Api.User]
                    let chats: [Api.Chat]
                    switch result {
                    case let .channelMessages(channelMessages):
                        receivedMessages = channelMessages.messages
                        users = channelMessages.users
                        chats = channelMessages.chats
                    case let .messages(messagesValue):
                        receivedMessages = messagesValue.messages
                        users = messagesValue.users
                        chats = messagesValue.chats
                    case .messagesNotModified:
                        return .single(nil)
                    case let .messagesSlice(messagesSlice):
                        receivedMessages = messagesSlice.messages
                        users = messagesSlice.users
                        chats = messagesSlice.chats
                    }
                    
                    return account.postbox.transaction { transaction -> RichTextMessageAttribute? in
                        var peerIsForum = false
                        if let peer = transaction.getPeer(id.peerId), peer.isForum {
                            peerIsForum = true
                        }
                        let storeMessage: StoreMessage?
                        if let scheduled {
                            guard let current = transaction.getMessage(id), current.stableId == scheduled.stableId,
                                  current.stableVersion == scheduled.stableVersion, current.timestamp == scheduled.timestamp else { return nil }
                            storeMessage = receivedMessages.lazy.compactMap {
                                StoreMessage(apiMessage: $0, accountPeerId: account.peerId, peerIsForum: peerIsForum)
                            }.first { value in
                                guard case let .Id(received) = value.id, received.peerId == id.peerId, received.id == id.id,
                                      value.timestamp == scheduled.timestamp else { return false }
                                return value.attributes.contains { ($0 as? RichTextMessageAttribute)?.instantPage.isComplete == true }
                            }
                        } else {
                            storeMessage = receivedMessages.first.flatMap { StoreMessage(apiMessage: $0, accountPeerId: account.peerId, peerIsForum: peerIsForum) }
                        }
                        updatePeers(transaction: transaction, accountPeerId: account.peerId, peers: AccumulatedPeers(chats: chats, users: users))
                        if let storeMessage {
                            transaction.updateMessage(id, update: { currentMessage in
                                var storeForwardInfo: StoreMessageForwardInfo?
                                if let forwardInfo = currentMessage.forwardInfo {
                                    storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
                                }
                                var updatedAttributes = currentMessage.attributes
                                if let updatedRichAttribute = storeMessage.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute {
                                    if let index = updatedAttributes.firstIndex(where: { $0 is RichTextMessageAttribute }), let previous = updatedAttributes[index] as? RichTextMessageAttribute {
                                        updatedAttributes[index] = RichTextMessageAttribute(instantPage: previous.instantPage, fullInstantPage: updatedRichAttribute.instantPage)
                                    }
                                }
                                
                                return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: updatedAttributes, media: currentMessage.media))
                            })
                        }
                        
                        return transaction.getMessage(id)?.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute
                    }
                }
            }
        }
    }
}

func _internal_monoforumPerformSuggestedPostAction(account: Account, id: EngineMessage.Id, action: TelegramEngine.Messages.MonoforumSuggestedPostAction) -> Signal<Never, NoError> {
    return account.postbox.transaction { transaction -> Api.InputPeer? in
        return transaction.getPeer(id.peerId).flatMap(apiInputPeer)
    }
    |> mapToSignal { inputPeer -> Signal<Never, NoError> in
        guard let inputPeer else {
            return .complete()
        }
        if id.namespace != Namespaces.Message.Cloud {
            return .complete()
        }
        
        var flags: Int32 = 0
        var timestamp: Int32?
        var rejectComment: String?
        switch action {
        case let .approve(timestampValue):
            timestamp = timestampValue
            if timestamp != nil {
                flags |= 1 << 0
            }
        case let .reject(commentValue):
            flags |= 1 << 1
            rejectComment = commentValue
            if rejectComment != nil {
                flags |= 1 << 2
            }
        }
        return account.network.request(Api.functions.messages.toggleSuggestedPostApproval(flags: flags, peer: inputPeer, msgId: id.id, scheduleDate: timestamp, rejectComment: rejectComment))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.Updates?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { updates -> Signal<Never, NoError> in
            if let updates {
                account.stateManager.addUpdates(updates)
            }
            
            return .complete()
        }
    }
}

// Every resource an outgoing message's media uploads from, including the media inside paid content and a rich
// message's page media (sent with no message media, uploaded from `RichTextMessageAttribute`).
func outgoingMessageMediaResources(media: [Media], attributes: [MessageAttribute]) -> [MediaResource] {
    var result: [MediaResource] = []
    func addFile(_ file: TelegramMediaFile) {
        result.append(file.resource)
        for representation in file.previewRepresentations {
            result.append(representation.resource)
        }
    }
    func add(_ media: Media) {
        if let file = media as? TelegramMediaFile {
            addFile(file)
        } else if let image = media as? TelegramMediaImage {
            for representation in image.representations {
                result.append(representation.resource)
            }
            if let video = image.video {
                addFile(video)
            }
        } else if let paidContent = media as? TelegramMediaPaidContent {
            for case let .full(media) in paidContent.extendedMedia {
                add(media)
            }
        }
    }
    for item in media {
        add(item)
    }
    for attribute in attributes {
        if let attribute = attribute as? RichTextMessageAttribute {
            for page in [attribute.instantPage] + (attribute.fullInstantPage.flatMap { [$0] } ?? []) {
                for item in page.rawMedia.values {
                    add(item)
                }
            }
        }
    }
    return result
}
