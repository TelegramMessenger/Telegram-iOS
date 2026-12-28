import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives


enum FetchChatListLocation {
    case general
    case group(PeerGroupId)
}

struct ParsedDialogs {
    let itemIds: [PeerId]
    /// The dialogs flagged pinned, in the answer's order (M8b: the first launch's root page carries its pinned chats).
    let pinnedItemIds: [PeerId]
    let peers: AccumulatedPeers
    
    let notificationSettings: [PeerId: PeerNotificationSettings]
    let readStates: [PeerId: [MessageId.Namespace: PeerReadState]]
    let mentionTagSummaries: [PeerId: MessageHistoryTagNamespaceSummary]
    let reactionTagSummaries: [PeerId: MessageHistoryTagNamespaceSummary]
    let pollVoteTagSummaries: [PeerId: MessageHistoryTagNamespaceSummary]
    let channelStates: [PeerId: Int32]
    let topMessageIds: [PeerId: MessageId]
    let storeMessages: [StoreMessage]
    /// Every forum topic the answer carried (`topics`), for `refreshStoredForumTopics`.
    let forumTopics: [Api.ForumTopic]
    let ttlPeriods: [PeerId: CachedPeerAutoremoveTimeout]
    let viewForumAsMessages: [PeerId: Bool]
    /// `dialog.spam`: the chats the server marked as spam (a private chat a non-contact opened), for
    /// `applyFetchedDialogSpamMarks`.
    let spamMarks: [PeerId: Bool]
    let inputStates: [(PeerId, Api.DraftMessage)]

    let lowerNonPinnedIndex: MessageIndex?
    let referencedFolders: [PeerGroupId: PeerGroupUnreadCountersSummary]
    /// The forum topics the answer carried in full (`threadDataOfFullForumTopics`).
    let answerThreadInfos: [PeerAndBoundThreadId: StoreMessageHistoryThreadData]
}

private func extractDialogsData(dialogs: Api.messages.Dialogs) -> (apiDialogs: [Api.Dialog], apiMessages: [Api.Message], apiChats: [Api.Chat], apiUsers: [Api.User], apiTopics: [Api.ForumTopic]?, apiIsAtLowestBoundary: Bool) {
    switch dialogs {
        case let .dialogs(dialogsData):
            let (dialogs, messages, chats, users, topics) = (dialogsData.dialogs, dialogsData.messages, dialogsData.chats, dialogsData.users, dialogsData.topics)
            return (dialogs, messages, chats, users, topics, true)
        case let .dialogsSlice(dialogsSliceData):
            let (_, dialogs, messages, chats, users, topics) = (dialogsSliceData.count, dialogsSliceData.dialogs, dialogsSliceData.messages, dialogsSliceData.chats, dialogsSliceData.users, dialogsSliceData.topics)
            return (dialogs, messages, chats, users, topics, false)
        case .dialogsNotModified:
            assertionFailure()
            return ([], [], [], [], nil, true)
    }
}

private func extractDialogsData(peerDialogs: Api.messages.PeerDialogs) -> (apiDialogs: [Api.Dialog], apiMessages: [Api.Message], apiChats: [Api.Chat], apiUsers: [Api.User], apiTopics: [Api.ForumTopic]?, apiIsAtLowestBoundary: Bool) {
    switch peerDialogs {
        case let .peerDialogs(peerDialogsData):
            let (dialogs, messages, chats, users, topics) = (peerDialogsData.dialogs, peerDialogsData.messages, peerDialogsData.chats, peerDialogsData.users, peerDialogsData.topics)
            return (dialogs, messages, chats, users, topics, false)
    }
}

private func parseDialogs(accountPeerId: PeerId, apiDialogs: [Api.Dialog], apiMessages: [Api.Message], apiChats: [Api.Chat], apiUsers: [Api.User], apiTopics: [Api.ForumTopic]?, apiIsAtLowestBoundary: Bool) -> ParsedDialogs {
    var notificationSettings: [PeerId: PeerNotificationSettings] = [:]
    var readStates: [PeerId: [MessageId.Namespace: PeerReadState]] = [:]
    var mentionTagSummaries: [PeerId: MessageHistoryTagNamespaceSummary] = [:]
    var reactionTagSummaries: [PeerId: MessageHistoryTagNamespaceSummary] = [:]
    var pollVoteTagSummaries: [PeerId: MessageHistoryTagNamespaceSummary] = [:]
    var channelStates: [PeerId: Int32] = [:]
    var topMessageIds: [PeerId: MessageId] = [:]
    var ttlPeriods: [PeerId: CachedPeerAutoremoveTimeout] = [:]
    var viewForumAsMessages: [PeerId: Bool] = [:]
    var spamMarks: [PeerId: Bool] = [:]
    
    var storeMessages: [StoreMessage] = []
    var nonPinnedDialogsTopMessageIds = Set<MessageId>()
    
    var referencedFolders: [PeerGroupId: PeerGroupUnreadCountersSummary] = [:]
    var itemIds: [PeerId] = []
    var pinnedItemIds: [PeerId] = []
    var inputStates: [(PeerId, Api.DraftMessage)] = []
    
    let peers = AccumulatedPeers(chats: apiChats, users: apiUsers)
    
    for dialog in apiDialogs {
        let apiPeer: Api.Peer
        let apiReadInboxMaxId: Int32
        let apiReadOutboxMaxId: Int32
        let apiTopMessage: Int32
        let apiUnreadCount: Int32
        let apiMarkedUnread: Bool
        let apiUnreadMentionsCount: Int32
        let apiUnreadReactionsCount: Int32
        let apiUnreadPollVoteCount: Int32
        var apiChannelPts: Int32?
        let apiNotificationSettings: Api.PeerNotifySettings
        switch dialog {
            case let .dialog(dialogData):
                let (flags, peer, topMessage, readInboxMaxId, readOutboxMaxId, unreadCount, unreadMentionsCount, unreadReactionsCount, unreadPollVoteCount, peerNotificationSettings, pts, ttlPeriod) = (dialogData.flags, dialogData.peer, dialogData.topMessage, dialogData.readInboxMaxId, dialogData.readOutboxMaxId, dialogData.unreadCount, dialogData.unreadMentionsCount, dialogData.unreadReactionsCount, dialogData.unreadPollVotesCount, dialogData.notifySettings, dialogData.pts, dialogData.ttlPeriod)
                if let peer = peers.get(peer.peerId) {
                    var isExluded = false
                    if let group = peer as? TelegramGroup {
                        if group.flags.contains(.deactivated) {
                            isExluded = true
                        }
                    }
                    if !isExluded {
                        itemIds.append(peer.id)
                        if (flags & (1 << 2)) != 0 {
                            pinnedItemIds.append(peer.id)
                        }
                    }
                }
                apiPeer = peer
                apiTopMessage = topMessage
                apiReadInboxMaxId = readInboxMaxId
                apiReadOutboxMaxId = readOutboxMaxId
                apiUnreadCount = unreadCount
                apiMarkedUnread = (flags & (1 << 3)) != 0
                apiUnreadMentionsCount = unreadMentionsCount
                apiUnreadReactionsCount = unreadReactionsCount
                apiUnreadPollVoteCount = unreadPollVoteCount
                apiNotificationSettings = peerNotificationSettings
                apiChannelPts = pts
            
                viewForumAsMessages[peer.peerId] = (flags & (1 << 6)) != 0
                spamMarks[peer.peerId] = (flags & (1 << 7)) != 0
                ttlPeriods[peer.peerId] = .known(ttlPeriod.flatMap(CachedPeerAutoremoveTimeout.Value.init(peerValue:)))
                        
                let isPinned = (flags & (1 << 2)) != 0
                if !isPinned {
                    nonPinnedDialogsTopMessageIds.insert(MessageId(peerId: peer.peerId, namespace: Namespaces.Message.Cloud, id: topMessage))
                }
                let peerId: PeerId
                switch apiPeer {
                    case let .peerUser(peerUserData):
                        let userId = peerUserData.userId
                        peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
                    case let .peerChat(peerChatData):
                        let chatId = peerChatData.chatId
                        peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(chatId))
                    case let .peerChannel(peerChannelData):
                        let channelId = peerChannelData.channelId
                        peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
                }

                // Every dialog, for the chat's AI composer style (`ai_style`, layer 234): a dialog without a draft has
                // no style, so it goes in as an empty draft. Only a non-empty draft is written as a draft.
                inputStates.append((peerId, dialogData.draft ?? .draftMessageEmpty(Api.DraftMessage.Cons_draftMessageEmpty(flags: 0, date: nil, aiStyle: nil))))

                if readStates[peerId] == nil {
                    readStates[peerId] = [:]
                }
                readStates[peerId]![Namespaces.Message.Cloud] = .idBased(maxIncomingReadId: apiReadInboxMaxId, maxOutgoingReadId: apiReadOutboxMaxId, maxKnownId: apiTopMessage, count: apiUnreadCount, markedUnread: apiMarkedUnread)
                
                if apiTopMessage != 0 {
                    mentionTagSummaries[peerId] = MessageHistoryTagNamespaceSummary(version: 1, count: apiUnreadMentionsCount, range: MessageHistoryTagNamespaceCountValidityRange(maxId: apiTopMessage))
                    reactionTagSummaries[peerId] = MessageHistoryTagNamespaceSummary(version: 1, count: apiUnreadReactionsCount, range: MessageHistoryTagNamespaceCountValidityRange(maxId: apiTopMessage))
                    pollVoteTagSummaries[peerId] = MessageHistoryTagNamespaceSummary(version: 1, count: apiUnreadPollVoteCount, range: MessageHistoryTagNamespaceCountValidityRange(maxId: apiTopMessage))
                    topMessageIds[peerId] = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: apiTopMessage)
                }
                
                if let apiChannelPts = apiChannelPts {
                    channelStates[peerId] = apiChannelPts
                }
                
                notificationSettings[peerId] = TelegramPeerNotificationSettings(apiSettings: apiNotificationSettings)
            case let .dialogCommunity(dialogCommunityData):
                let peerId = peerIdFromApiCommunityId(dialogCommunityData.communityId)
                if let community = peers.get(peerId) as? TelegramCommunity, community.collapsedInDialogs == true {
                    itemIds.append(peerId)
                }
                notificationSettings[peerId] = TelegramPeerNotificationSettings(apiSettings: dialogCommunityData.notifySettings)
            case let .dialogFolder(dialogFolderData):
                let (folder, unreadMutedPeersCount, unreadMutedMessagesCount) = (dialogFolderData.folder, dialogFolderData.unreadMutedPeersCount, dialogFolderData.unreadMutedMessagesCount)
                switch folder {
                    case let .folder(folderData):
                        let id = folderData.id
                        referencedFolders[PeerGroupId(rawValue: id)] = PeerGroupUnreadCountersSummary(all: PeerGroupUnreadCounters(messageCount: unreadMutedMessagesCount, chatCount: unreadMutedPeersCount))
                }
        }
    }
    
    var lowerNonPinnedIndex: MessageIndex?
    
    for message in apiMessages {
        var peerIsForum = false
        if let peerId = message.peerId, let peer = peers.get(peerId), peer.isForumOrMonoForum {
            peerIsForum = true
        }
        if let storeMessage = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: peerIsForum) {
            var updatedStoreMessage = storeMessage
            if case let .Id(id) = storeMessage.id {
                if let channelPts = channelStates[id.peerId] {
                    var updatedAttributes = storeMessage.attributes
                    updatedAttributes.append(ChannelMessageStateVersionAttribute(pts: channelPts))
                    updatedStoreMessage = updatedStoreMessage.withUpdatedAttributes(updatedAttributes)
                }
                
                if !apiIsAtLowestBoundary, nonPinnedDialogsTopMessageIds.contains(id) {
                    let index = MessageIndex(id: id, timestamp: storeMessage.timestamp)
                    if lowerNonPinnedIndex == nil || lowerNonPinnedIndex! > index {
                        lowerNonPinnedIndex = index
                    }
                }
            }
            storeMessages.append(updatedStoreMessage)
        }
    }
    
    return ParsedDialogs(
        itemIds: itemIds,
        pinnedItemIds: pinnedItemIds,
        peers: peers,
        notificationSettings: notificationSettings,
        readStates: readStates,
        mentionTagSummaries: mentionTagSummaries,
        reactionTagSummaries: reactionTagSummaries,
        pollVoteTagSummaries: pollVoteTagSummaries,
        channelStates: channelStates,
        topMessageIds: topMessageIds,
        storeMessages: storeMessages,
        forumTopics: apiTopics ?? [],
        ttlPeriods: ttlPeriods,
        viewForumAsMessages: viewForumAsMessages,
        spamMarks: spamMarks,
        inputStates: inputStates,

        lowerNonPinnedIndex: lowerNonPinnedIndex,
        referencedFolders: referencedFolders,
        answerThreadInfos: threadDataOfFullForumTopics(apiTopics)
    )
}

struct FetchedChatList {
    var chatPeerIds: [PeerId]
    var peers: AccumulatedPeers
    var notificationSettings: [PeerId: PeerNotificationSettings]
    var ttlPeriods: [PeerId: CachedPeerAutoremoveTimeout]
    var viewForumAsMessages: [PeerId: Bool]
    /// `dialog.spam` of every fetched dialog (`applyFetchedDialogSpamMarks`).
    var spamMarks: [PeerId: Bool] = [:]
    var readStates: [PeerId: [MessageId.Namespace: PeerReadState]]
    var mentionTagSummaries: [PeerId: MessageHistoryTagNamespaceSummary]
    var reactionTagSummaries: [PeerId: MessageHistoryTagNamespaceSummary]
    var pollVoteTagSummaries: [PeerId: MessageHistoryTagNamespaceSummary]
    var channelStates: [PeerId: Int32]
    var storeMessages: [StoreMessage]
    /// The top messages of the forum topics `resolveForumThreads` fetched for the page: not the forum's top, so they are
    /// stored apart from `storeMessages` and clear no hole (the no-hidden-gap design's R3).
    var topicTopMessages: [StoreMessage] = []
    /// Every forum topic the answers carried (`topics`): the page's write refreshes the stored ones with them
    /// (`refreshStoredForumTopics`).
    var forumTopics: [Api.ForumTopic] = []
    /// The top message of every fetched dialog whose `top_message` is not 0: the page's own, the pinned ones and,
    /// on a `.general` page, the archived ones fetched from the folders it references. Read only by the account
    /// reset's ghost-tail rule (`storedCloudMessagesAboveTopMessages`).
    var topMessageIds: [PeerId: MessageId]
    
    var lowerNonPinnedIndex: MessageIndex?
    
    var pinnedItemIds: [PeerId]?
    var folderSummaries: [PeerGroupId: PeerGroupUnreadCountersSummary]
    var peerGroupIds: [PeerId: PeerGroupId]
    /// The archive's first page was left out after server errors; the page's write notes it (`noteArchivePage`).
    var archiveWasLeftOut: Bool = false
    var threadInfos: [PeerAndBoundThreadId: StoreMessageHistoryThreadData]
    /// The drafts of the monoforum threads `resolveForumThreads` fetched for the page (the truth server's drafts, finding
    /// A; owner, 2026-11-05: "Apply it (Recommended)"), applied with `inputStates`' guard.
    var threadInputStates: [(PeerAndBoundThreadId, Api.DraftMessage)] = []
    var inputStates: [(PeerId, Api.DraftMessage)]
    /// The forum topics the answers carried in full (`threadDataOfFullForumTopics`): `resolveForumThreads` moves a
    /// missing one into `threadInfos` instead of requesting it.
    var answerThreadInfos: [PeerAndBoundThreadId: StoreMessageHistoryThreadData] = [:]

    /// The forum and monoforum topics (and a bot's) the page's messages are in.
    var forumThreadIds: Set<PeerAndBoundThreadId> {
        var result = Set<PeerAndBoundThreadId>()
        for message in self.storeMessages {
            if let threadId = message.threadId {
                // `get` also covers `users`, where the chat list's users (bots with topics among them) are.
                let peer = self.peers.get(message.id.peerId)
                if let channel = peer as? TelegramChannel, case .group = channel.info, (channel.flags.contains(.isForum) || channel.flags.contains(.isMonoforum)) {
                    result.insert(PeerAndBoundThreadId(peerId: message.id.peerId, threadId: threadId))
                } else if let user = peer as? TelegramUser, let botInfo = user.botInfo, botInfo.flags.contains(.hasForum) {
                    result.insert(PeerAndBoundThreadId(peerId: message.id.peerId, threadId: threadId))
                }
            }
        }
        return result
    }
}

/// The first launch's page (M8b) from its batch's two answers: the root list's top page, pinned chats included, and the
/// archive's (nil: the archive answered an error, an empty page). It is the account reset's `FetchedChatList` with no
/// request of its own: the root's pinned chats are its dialogs flagged pinned, in the answer's order (never nil: none
/// pinned is an empty list); every chat of the archive's page is the archive's (`peerGroupIds`); the drafts are the
/// root's, as the reset's page has them; the forum topics are those the answers carried in full (no
/// `resolveForumThreads`: the others are the write's follow-ups), and custom emoji are follow-ups too (no fetch).
func fetchedFirstLaunchPage(root: Api.messages.Dialogs, archive: Api.messages.Dialogs?, accountPeerId: PeerId) -> FetchedChatList {
    let rootData = extractDialogsData(dialogs: root)
    let parsedRoot = parseDialogs(accountPeerId: accountPeerId, apiDialogs: rootData.apiDialogs, apiMessages: rootData.apiMessages, apiChats: rootData.apiChats, apiUsers: rootData.apiUsers, apiTopics: rootData.apiTopics, apiIsAtLowestBoundary: rootData.apiIsAtLowestBoundary)
    var result = FetchedChatList(
        chatPeerIds: parsedRoot.itemIds,
        peers: parsedRoot.peers,
        notificationSettings: parsedRoot.notificationSettings,
        ttlPeriods: parsedRoot.ttlPeriods,
        viewForumAsMessages: parsedRoot.viewForumAsMessages,
        spamMarks: parsedRoot.spamMarks,
        readStates: parsedRoot.readStates,
        mentionTagSummaries: parsedRoot.mentionTagSummaries,
        reactionTagSummaries: parsedRoot.reactionTagSummaries,
        pollVoteTagSummaries: parsedRoot.pollVoteTagSummaries,
        channelStates: parsedRoot.channelStates,
        storeMessages: parsedRoot.storeMessages,
        topMessageIds: parsedRoot.topMessageIds,
        lowerNonPinnedIndex: parsedRoot.lowerNonPinnedIndex,
        pinnedItemIds: parsedRoot.pinnedItemIds,
        folderSummaries: parsedRoot.referencedFolders,
        peerGroupIds: [:],
        threadInfos: [:],
        inputStates: parsedRoot.inputStates,
        answerThreadInfos: parsedRoot.answerThreadInfos
    )
    if let archive {
        let archiveData = extractDialogsData(dialogs: archive)
        let parsedArchive = parseDialogs(accountPeerId: accountPeerId, apiDialogs: archiveData.apiDialogs, apiMessages: archiveData.apiMessages, apiChats: archiveData.apiChats, apiUsers: archiveData.apiUsers, apiTopics: archiveData.apiTopics, apiIsAtLowestBoundary: archiveData.apiIsAtLowestBoundary)
        for peerId in parsedArchive.itemIds {
            result.peerGroupIds[peerId] = Namespaces.PeerGroup.archive
        }
        result.peers = result.peers.union(with: parsedArchive.peers)
        result.notificationSettings.merge(parsedArchive.notificationSettings, uniquingKeysWith: { _, updated in updated })
        result.ttlPeriods.merge(parsedArchive.ttlPeriods, uniquingKeysWith: { _, updated in updated })
        result.viewForumAsMessages.merge(parsedArchive.viewForumAsMessages, uniquingKeysWith: { _, updated in updated })
        result.spamMarks.merge(parsedArchive.spamMarks, uniquingKeysWith: { _, updated in updated })
        result.readStates.merge(parsedArchive.readStates, uniquingKeysWith: { _, updated in updated })
        result.mentionTagSummaries.merge(parsedArchive.mentionTagSummaries, uniquingKeysWith: { _, updated in updated })
        result.reactionTagSummaries.merge(parsedArchive.reactionTagSummaries, uniquingKeysWith: { _, updated in updated })
        result.pollVoteTagSummaries.merge(parsedArchive.pollVoteTagSummaries, uniquingKeysWith: { _, updated in updated })
        result.channelStates.merge(parsedArchive.channelStates, uniquingKeysWith: { _, updated in updated })
        result.storeMessages.append(contentsOf: parsedArchive.storeMessages)
        // The archived dialogs are listed only in `peerGroupIds`; with their tops merged, the ghost-tail rule knows the
        // top of each.
        result.topMessageIds.merge(parsedArchive.topMessageIds, uniquingKeysWith: { _, updated in updated })
        result.answerThreadInfos.merge(parsedArchive.answerThreadInfos, uniquingKeysWith: { _, updated in updated })
    }
    // The topics the page's messages are in that the answers carried in full, as `resolveForumThreads` takes them.
    for threadId in result.forumThreadIds {
        if let data = result.answerThreadInfos[threadId] {
            result.threadInfos[threadId] = data
        }
    }
    return result
}

/// How many dialogs a chat-list hole's page asks for (M7a, the owner: "Make it 50 then the rest", on both paths): the
/// root list's top hole (no offset peer: the first page, with the pinned chats) 50, so the top of the chat list is stored
/// sooner; every later page and the archive's 100, as before.
let chatListFirstPageLimit: Int32 = 50

func chatListPageLimit(location: FetchChatListLocation, upperBound: MessageIndex) -> Int32 {
    if case .general = location, upperBound.id.peerId.namespace == Namespaces.Peer.Empty {
        return chatListFirstPageLimit
    }
    return 100
}

func fetchChatList(accountPeerId: PeerId, postbox: Postbox, network: Network, location: FetchChatListLocation, upperBound: MessageIndex, hash: Int64, limit: Int32, resolvesEmoji: Bool = true) -> Signal<FetchedChatList?, NoError> {
    return fetchChatListAttempt(accountPeerId: accountPeerId, postbox: postbox, network: network, location: location, upperBound: upperBound, hash: hash, limit: limit, retries: true, resolvesEmoji: resolvesEmoji)
    |> `catch` { _ -> Signal<FetchedChatList?, NoError> in
        // With retries no request fails: every error is retried.
        return .complete()
    }
}

/// A folder's first page after a server error (5xx): asked once more, then left out (nil). The archive is asked for apart
/// (`LeftOutArchive`); the main list must not wait for it (`messages.getDialogs` answered `500 RPC_CALL_FAIL` for one
/// account's archive every time, and the account showed no chats at all).
private func folderPageLeftOutAfterServerErrors<T>(_ signal: Signal<T?, MTRpcError>) -> Signal<T?, MTRpcError> {
    return signal
    |> retry(retryOnError: isServerError, delayIncrement: 0.2, maxDelay: 5.0, maxRetries: 2, onQueue: .concurrentDefaultQueue())
    |> `catch` { error -> Signal<T?, MTRpcError> in
        return isServerError(error) ? .single(nil) : .fail(error)
    }
}

func isServerError(_ error: MTRpcError) -> Bool {
    return error.errorCode == -500 || (500 ..< 600).contains(error.errorCode)
}

/// `fetchChatList`'s page: with `retries`, every request retried until it answers (`retryRequest`, the pinned chats'
/// `retryRequestIfNotFrozen`), as `fetchChatList`; without, each request is sent once and its error ends the page
/// (the core path's chat-list machine owns the retries, M4), the pinned chats' FROZEN_METHOD_INVALID still a missing
/// answer. `resolvesEmoji` false (the core path, M7b): the page's unknown custom emoji are follow-ups, not fetched first.
func fetchChatListAttempt(accountPeerId: PeerId, postbox: Postbox, network: Network, location: FetchChatListLocation, upperBound: MessageIndex, hash: Int64, limit: Int32, retries: Bool, resolvesEmoji: Bool = true) -> Signal<FetchedChatList?, MTRpcError> {
    return postbox.stateView()
    |> mapToSignal { view -> Signal<AuthorizedAccountState, NoError> in
        if let state = view.state as? AuthorizedAccountState {
            return .single(state)
        } else {
            return .complete()
        }
    }
    |> take(1)
    |> castError(MTRpcError.self)
    |> mapToSignal { _ -> Signal<FetchedChatList?, MTRpcError> in
        let offset: Signal<(Int32, Int32, Api.InputPeer), NoError>
        if upperBound.id.peerId.namespace == Namespaces.Peer.Empty {
            offset = single((0, 0, Api.InputPeer.inputPeerEmpty), NoError.self)
        } else {
            offset = postbox.loadedPeerWithId(upperBound.id.peerId)
            |> take(1)
            |> map { peer in
                return (upperBound.timestamp, upperBound.id.id, apiInputPeer(peer) ?? .inputPeerEmpty)
            }
        }
        
        return offset
        |> castError(MTRpcError.self)
        |> mapToSignal { (timestamp, id, peer) -> Signal<FetchedChatList?, MTRpcError> in
            let additionalPinnedChats: Signal<Api.messages.PeerDialogs?, MTRpcError>
            if case .inputPeerEmpty = peer, timestamp == 0 {
                let folderId: Int32
                switch location {
                    case .general:
                        folderId = 0
                    case let .group(groupId):
                        folderId = groupId.rawValue
                }
                let pinnedRequest = network.request(Api.functions.messages.getPinnedDialogs(folderId: folderId))
                if retries {
                    additionalPinnedChats = pinnedRequest
                    |> retryRequestIfNotFrozen
                    |> castError(MTRpcError.self)
                } else {
                    additionalPinnedChats = pinnedRequest
                    |> map(Optional.init)
                    |> `catch` { error -> Signal<Api.messages.PeerDialogs?, MTRpcError> in
                        if error.errorDescription == "FROZEN_METHOD_INVALID" {
                            return .single(nil)
                        }
                        return .fail(error)
                    }
                }
            } else {
                additionalPinnedChats = .single(nil)
            }
            
            var flags: Int32 = 1 << 1
            let requestFolderId: Int32
            
            switch location {
                case .general:
                    requestFolderId = 0
                case let .group(groupId):
                    flags |= 1 << 0
                    requestFolderId = groupId.rawValue
            }
            let dialogsRequest = network.request(Api.functions.messages.getDialogs(flags: flags, folderId: requestFolderId, offsetDate: timestamp, offsetId: id, offsetPeer: peer, limit: limit, hash: hash), failOnServerErrors: !retries)
            let requestChats: Signal<Api.messages.Dialogs, MTRpcError> = retries ? (dialogsRequest |> retryRequest |> castError(MTRpcError.self)) : dialogsRequest
            
            return combineLatest(requestChats, additionalPinnedChats)
            |> mapToSignal { remoteChats, pinnedChats -> Signal<FetchedChatList?, MTRpcError> in
                if case .dialogsNotModified = remoteChats {
                    return .single(nil)
                }
                let extractedRemoteDialogs = extractDialogsData(dialogs: remoteChats)
                let parsedRemoteChats = parseDialogs(accountPeerId: accountPeerId, apiDialogs: extractedRemoteDialogs.apiDialogs, apiMessages: extractedRemoteDialogs.apiMessages, apiChats: extractedRemoteDialogs.apiChats, apiUsers: extractedRemoteDialogs.apiUsers, apiTopics: extractedRemoteDialogs.apiTopics, apiIsAtLowestBoundary: extractedRemoteDialogs.apiIsAtLowestBoundary)
                var parsedPinnedChats: ParsedDialogs?
                if let pinnedChats = pinnedChats {
                    let extractedPinnedChats = extractDialogsData(peerDialogs: pinnedChats)
                    parsedPinnedChats = parseDialogs(accountPeerId: accountPeerId, apiDialogs: extractedPinnedChats.apiDialogs, apiMessages: extractedPinnedChats.apiMessages, apiChats: extractedPinnedChats.apiChats, apiUsers: extractedPinnedChats.apiUsers, apiTopics: extractedPinnedChats.apiTopics, apiIsAtLowestBoundary: extractedPinnedChats.apiIsAtLowestBoundary)
                }
                
                var combinedReferencedFolders = Set<PeerGroupId>()
                combinedReferencedFolders.formUnion(parsedRemoteChats.referencedFolders.keys)
                if let parsedPinnedChats = parsedPinnedChats {
                    combinedReferencedFolders.formUnion(Set(parsedPinnedChats.referencedFolders.keys))
                }
                
                var folderSignals: [Signal<(PeerGroupId, ParsedDialogs?), MTRpcError>] = []
                if case .general = location {
                    for groupId in combinedReferencedFolders {
                        let flags: Int32 = 1 << 1
                        let feedRequest = network.request(Api.functions.messages.getDialogs(flags: flags, folderId: groupId.rawValue, offsetDate: 0, offsetId: 0, offsetPeer: .inputPeerEmpty, limit: 32, hash: 0), failOnServerErrors: true)
                        |> map { result -> ParsedDialogs? in
                            let extractedData = extractDialogsData(dialogs: result)
                            let parsedChats = parseDialogs(accountPeerId: accountPeerId, apiDialogs: extractedData.apiDialogs, apiMessages: extractedData.apiMessages, apiChats: extractedData.apiChats, apiUsers: extractedData.apiUsers, apiTopics: extractedData.apiTopics, apiIsAtLowestBoundary: extractedData.apiIsAtLowestBoundary)
                            return parsedChats
                        }
                        |> folderPageLeftOutAfterServerErrors
                        |> map { parsedChats in (groupId, parsedChats) }
                        let requestFeed = retries ? (feedRequest |> retryRequest |> castError(MTRpcError.self)) : feedRequest
                        folderSignals.append(requestFeed)
                    }
                }
                
                return combineLatest(folderSignals)
                |> mapToSignal { folders -> Signal<FetchedChatList?, MTRpcError> in
                    var peers = AccumulatedPeers()
                    var notificationSettings: [PeerId: PeerNotificationSettings] = [:]
                    var ttlPeriods: [PeerId: CachedPeerAutoremoveTimeout] = [:]
                    var viewForumAsMessages: [PeerId: Bool] = [:]
                    var spamMarks: [PeerId: Bool] = [:]
                    var readStates: [PeerId: [MessageId.Namespace: PeerReadState]] = [:]
                    var mentionTagSummaries: [PeerId: MessageHistoryTagNamespaceSummary] = [:]
                    var reactionTagSummaries: [PeerId: MessageHistoryTagNamespaceSummary] = [:]
                    var pollVoteTagSummaries: [PeerId: MessageHistoryTagNamespaceSummary] = [:]
                    var channelStates: [PeerId: Int32] = [:]
                    var storeMessages: [StoreMessage] = []
                    var forumTopics: [Api.ForumTopic] = []
                    var topMessageIds: [PeerId: MessageId] = [:]
                    var answerThreadInfos: [PeerAndBoundThreadId: StoreMessageHistoryThreadData] = [:]
                    
                    peers = peers.union(with: parsedRemoteChats.peers)
                    notificationSettings.merge(parsedRemoteChats.notificationSettings, uniquingKeysWith: { _, updated in updated })
                    ttlPeriods.merge(parsedRemoteChats.ttlPeriods, uniquingKeysWith: { _, updated in updated })
                    viewForumAsMessages.merge(parsedRemoteChats.viewForumAsMessages, uniquingKeysWith: { _, updated in updated })
                    spamMarks.merge(parsedRemoteChats.spamMarks, uniquingKeysWith: { _, updated in updated })
                    readStates.merge(parsedRemoteChats.readStates, uniquingKeysWith: { _, updated in updated })
                    mentionTagSummaries.merge(parsedRemoteChats.mentionTagSummaries, uniquingKeysWith: { _, updated in updated })
                    reactionTagSummaries.merge(parsedRemoteChats.reactionTagSummaries, uniquingKeysWith: { _, updated in updated })
                    pollVoteTagSummaries.merge(parsedRemoteChats.pollVoteTagSummaries, uniquingKeysWith: { _, updated in updated })
                    channelStates.merge(parsedRemoteChats.channelStates, uniquingKeysWith: { _, updated in updated })
                    storeMessages.append(contentsOf: parsedRemoteChats.storeMessages)
                    forumTopics.append(contentsOf: parsedRemoteChats.forumTopics)
                    topMessageIds.merge(parsedRemoteChats.topMessageIds, uniquingKeysWith: { _, updated in updated })
                    answerThreadInfos.merge(parsedRemoteChats.answerThreadInfos, uniquingKeysWith: { _, updated in updated })
                    
                    if let parsedPinnedChats = parsedPinnedChats {
                        peers = peers.union(with: parsedPinnedChats.peers)
                        notificationSettings.merge(parsedPinnedChats.notificationSettings, uniquingKeysWith: { _, updated in updated })
                        ttlPeriods.merge(parsedPinnedChats.ttlPeriods, uniquingKeysWith: { _, updated in updated })
                        viewForumAsMessages.merge(parsedPinnedChats.viewForumAsMessages, uniquingKeysWith: { _, updated in updated })
                        spamMarks.merge(parsedPinnedChats.spamMarks, uniquingKeysWith: { _, updated in updated })
                        readStates.merge(parsedPinnedChats.readStates, uniquingKeysWith: { _, updated in updated })
                        mentionTagSummaries.merge(parsedPinnedChats.mentionTagSummaries, uniquingKeysWith: { _, updated in updated })
                        reactionTagSummaries.merge(parsedPinnedChats.reactionTagSummaries, uniquingKeysWith: { _, updated in updated })
                        pollVoteTagSummaries.merge(parsedPinnedChats.pollVoteTagSummaries, uniquingKeysWith: { _, updated in updated })
                        channelStates.merge(parsedPinnedChats.channelStates, uniquingKeysWith: { _, updated in updated })
                        storeMessages.append(contentsOf: parsedPinnedChats.storeMessages)
                        forumTopics.append(contentsOf: parsedPinnedChats.forumTopics)
                        topMessageIds.merge(parsedPinnedChats.topMessageIds, uniquingKeysWith: { _, updated in updated })
                        answerThreadInfos.merge(parsedPinnedChats.answerThreadInfos, uniquingKeysWith: { _, updated in updated })
                    }
                    
                    var peerGroupIds: [PeerId: PeerGroupId] = [:]
                    
                    if case let .group(groupId) = location {
                        for peerId in parsedRemoteChats.itemIds {
                            peerGroupIds[peerId] = groupId
                        }
                    }
                    
                    var archiveWasLeftOut = false
                    for (groupId, folderChats) in folders {
                        guard let folderChats else {
                            archiveWasLeftOut = archiveWasLeftOut || groupId == Namespaces.PeerGroup.archive
                            continue
                        }
                        for peerId in folderChats.itemIds {
                            peerGroupIds[peerId] = groupId
                        }
                        peers = peers.union(with: folderChats.peers)
                        notificationSettings.merge(folderChats.notificationSettings, uniquingKeysWith: { _, updated in updated })
                        ttlPeriods.merge(folderChats.ttlPeriods, uniquingKeysWith: { _, updated in updated })
                        viewForumAsMessages.merge(folderChats.viewForumAsMessages, uniquingKeysWith: { _, updated in updated })
                        spamMarks.merge(folderChats.spamMarks, uniquingKeysWith: { _, updated in updated })
                        readStates.merge(folderChats.readStates, uniquingKeysWith: { _, updated in updated })
                        mentionTagSummaries.merge(folderChats.mentionTagSummaries, uniquingKeysWith: { _, updated in updated })
                        reactionTagSummaries.merge(folderChats.reactionTagSummaries, uniquingKeysWith: { _, updated in updated })
                        pollVoteTagSummaries.merge(folderChats.pollVoteTagSummaries, uniquingKeysWith: { _, updated in updated })
                        channelStates.merge(folderChats.channelStates, uniquingKeysWith: { _, updated in updated })
                        storeMessages.append(contentsOf: folderChats.storeMessages)
                        forumTopics.append(contentsOf: folderChats.forumTopics)
                        // The archived dialogs are listed only in `peerGroupIds`; with their tops merged, the
                        // ghost-tail rule knows the top of one whose top message the page does not carry.
                        topMessageIds.merge(folderChats.topMessageIds, uniquingKeysWith: { _, updated in updated })
                        answerThreadInfos.merge(folderChats.answerThreadInfos, uniquingKeysWith: { _, updated in updated })
                    }
                    
                    var pinnedItemIds: [PeerId]?
                    if let parsedPinnedChats = parsedPinnedChats {
                        var array: [PeerId] = []
                        for peerId in parsedPinnedChats.itemIds {
                            if case let .group(groupId) = location {
                                peerGroupIds[peerId] = groupId
                            }
                            array.append(peerId)
                        }
                        pinnedItemIds = array
                    }
                    
                    var folderSummaries: [PeerGroupId: PeerGroupUnreadCountersSummary] = [:]
                    for (groupId, summary) in parsedRemoteChats.referencedFolders {
                        folderSummaries[groupId] = summary
                    }
                    if let parsedPinnedChats = parsedPinnedChats {
                        for (groupId, summary) in parsedPinnedChats.referencedFolders {
                            folderSummaries[groupId] = summary
                        }
                    }
                    
                    let result: FetchedChatList? = FetchedChatList(
                        chatPeerIds: parsedRemoteChats.itemIds + (pinnedItemIds ?? []),
                        peers: peers,
                        notificationSettings: notificationSettings,
                        ttlPeriods: ttlPeriods,
                        viewForumAsMessages: viewForumAsMessages,
                        spamMarks: spamMarks,
                        readStates: readStates,
                        mentionTagSummaries: mentionTagSummaries,
                        reactionTagSummaries: reactionTagSummaries,
                        pollVoteTagSummaries: pollVoteTagSummaries,
                        channelStates: channelStates,
                        storeMessages: storeMessages,
                        forumTopics: forumTopics,
                        topMessageIds: topMessageIds,
                    
                        lowerNonPinnedIndex: parsedRemoteChats.lowerNonPinnedIndex,
                    
                        pinnedItemIds: pinnedItemIds,
                        folderSummaries: folderSummaries,
                        peerGroupIds: peerGroupIds,
                        archiveWasLeftOut: archiveWasLeftOut,
                        threadInfos: [:],
                        // A pinned chat appears in both the remote and pinned responses, so the same peer's draft
                        // can be listed twice here. That is intentionally not deduped: `_internal_applyFetchedChatInputStates`
                        // is idempotent — after the first apply, the second pass reads the just-written (equal) local
                        // timestamp and its strict newer-wins guard skips it. Don't drop the guard without deduping here.
                        inputStates: parsedRemoteChats.inputStates + (parsedPinnedChats?.inputStates ?? []),
                        answerThreadInfos: answerThreadInfos
                    )
                    return resolveUnknownEmojiFiles(postbox: postbox, source: .network(network), messages: resolvesEmoji ? storeMessages : [], reactions: [], result: result)
                    |> mapToSignal { result in
                        if let result = result {
                            return resolveForumThreads(accountPeerId: accountPeerId, postbox: postbox, source: .network(network), fetchedChatList: result)
                            |> map(Optional.init)
                        } else {
                            return .single(result)
                        }
                    }
                    |> castError(MTRpcError.self)
                }
            }
        }
    }
}

/// Stores `dialog.spam` of fetched dialogs as `PeerStatusSettings.Flags.spam`, so that a chat list row shows the mark
/// before the chat's own settings (`peerSettings.spam`) were ever fetched. Only users are marked.
func applyFetchedDialogSpamMarks(transaction: Transaction, spamMarks: [PeerId: Bool]) {
    for (peerId, isSpam) in spamMarks {
        if peerId.namespace != Namespaces.Peer.CloudUser {
            continue
        }
        transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, current in
            return cachedPeerDataWithDialogSpamMark(current: current, isSpam: isSpam)
        })
    }
}

/// A user's cached data with a dialog's `spam` flag as its mark; `current` itself when the mark is already that.
func cachedPeerDataWithDialogSpamMark(current: CachedPeerData?, isSpam: Bool) -> CachedPeerData? {
    let currentData = current as? CachedUserData
    let currentIsSpam = currentData?.peerStatusSettings?.flags.contains(.spam) ?? false
    if currentIsSpam == isSpam {
        return current
    }
    var peerStatusSettings = currentData?.peerStatusSettings ?? PeerStatusSettings()
    if isSpam {
        peerStatusSettings.flags.insert(.spam)
    } else {
        peerStatusSettings.flags.remove(.spam)
    }
    return (currentData ?? CachedUserData()).withUpdatedPeerStatusSettings(peerStatusSettings)
}
