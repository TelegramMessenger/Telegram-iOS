import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

struct AccumulatedPeers {
    var peers: [PeerId: Peer] = [:]
    var users: [PeerId: Api.User] = [:]
    var chats: [PeerId: Api.Chat] = [:]
    
    var allIds: Set<PeerId> {
        var result = Set<PeerId>()
        for (id, _) in self.peers {
            result.insert(id)
        }
        for (id, _) in self.users {
            result.insert(id)
        }
        return result
    }
    
    init() {
    }
    
    init(transaction: Transaction, chats: [Api.Chat], users: [Api.User]) {
        for chat in chats {
            if let groupOrChannel = mergeGroupOrChannel(lhs: transaction.getPeer(chat.peerId), rhs: chat) {
                self.peers[groupOrChannel.id] = groupOrChannel
            }
        }
        for user in users {
            self.users[user.peerId] = user
        }
        for chat in chats {
            self.chats[chat.peerId] = chat
        }
    }
    
    init(chats: [Api.Chat], users: [Api.User]) {
        for chat in chats {
            if let groupOrChannel = parseTelegramGroupOrChannel(chat: chat) {
                self.peers[groupOrChannel.id] = groupOrChannel
            }
        }
        for user in users {
            self.users[user.peerId] = user
        }
        for chat in chats {
            self.chats[chat.peerId] = chat
        }
    }
    
    init(users: [Api.User]) {
        for user in users {
            self.users[user.peerId] = user
        }
    }
    
    init(peers: [Peer]) {
        for peer in peers {
            self.peers[peer.id] = peer
        }
    }
    
    func union(with other: AccumulatedPeers) -> AccumulatedPeers {
        var result = self
        
        for (id, peer) in other.peers {
            result.peers[id] = peer
        }
        for (id, user) in other.users {
            result.users[id] = user
        }
        for (id, chat) in other.chats {
            result.chats[id] = chat
        }
        
        return result
    }
    
    func get(_ id: PeerId) -> Peer? {
        if let peer = self.peers[id] {
            return peer
        } else if let user = self.users[id] {
            return TelegramUser(user: user)
        } else {
            return nil
        }
    }
}

func messageFilterForTagMask(_ tagMask: MessageTags) -> Api.MessagesFilter? {
    if tagMask == .photoOrVideo {
        return .inputMessagesFilterPhotoVideo
    } else if tagMask == .photo {
        return .inputMessagesFilterPhotos
    } else if tagMask == .video {
        return .inputMessagesFilterVideo
    } else if tagMask == .file {
        return .inputMessagesFilterDocument
    } else if tagMask == .music {
        return .inputMessagesFilterMusic
    } else if tagMask == .webPage {
        return .inputMessagesFilterUrl
    } else if tagMask == .voiceOrInstantVideo {
        return .inputMessagesFilterRoundVoice
    } else if tagMask == .gif {
        return .inputMessagesFilterGif
    } else if tagMask == .pinned {
        return .inputMessagesFilterPinned
    } else if tagMask == .voice {
        return .inputMessagesFilterVoice
    } else if tagMask == .roundVideo {
        return .inputMessagesFilterRoundVideo
    } else if tagMask == .polls {
        return .inputMessagesFilterPoll
    } else {
        return nil
    }
}

enum FetchMessageHistoryHoleSource {
    case network(Network)
    case download(Download)
    
    func request<T>(_ data: (FunctionDescription, Buffer, DeserializeFunctionResponse<T>), automaticFloodWait: Bool = true) -> Signal<T, MTRpcError> {
        switch self {
        case let .network(network):
            return network.request(data, automaticFloodWait: automaticFloodWait)
        case let .download(download):
            return download.request(data, automaticFloodWait: automaticFloodWait)
        }
    }
}

func resolveUnknownEmojiFiles<T>(postbox: Postbox, source: FetchMessageHistoryHoleSource, messages: [StoreMessage], reactions: [MessageReaction.Reaction], result: T) -> Signal<T, NoError> {
    var fileIds = Set<Int64>()
    
    for message in messages {
        extractEmojiFileIds(message: message, fileIds: &fileIds)
    }
    
    for reaction in reactions {
        if case let .custom(fileId) = reaction {
            fileIds.insert(fileId)
        }
    }
    
    if fileIds.isEmpty {
        return .single(result)
    } else {
        return postbox.transaction { transaction -> Set<Int64> in
            return transaction.filterStoredMediaIds(namespace: Namespaces.Media.CloudFile, ids: fileIds)
        }
        |> mapToSignal { unknownIds -> Signal<T, NoError> in
            if unknownIds.isEmpty {
                return .single(result)
            } else {
                var signals: [Signal<[Api.Document]?, NoError>] = []
                var remainingIds = Array(unknownIds)
                while !remainingIds.isEmpty {
                    let partIdCount = min(100, remainingIds.count)
                    let partIds = remainingIds.prefix(partIdCount)
                    remainingIds.removeFirst(partIdCount)
                    // Asked again after a transient failure until the server answers (M7b's D3; the owner, A1: both
                    // paths). A definite answer ends it, logged.
                    let partCount = partIds.count
                    signals.append(requestRetryingTransientErrorsEndingOnDefiniteAnswer(source.request(Api.functions.messages.getCustomEmojiDocuments(documentId: Array(partIds))), logTag: "State", describe: {
                        return "\(partCount) custom emoji files"
                    }))
                }
                
                return combineLatest(signals)
                |> mapToSignal { documentSets -> Signal<T, NoError> in
                    return postbox.transaction { transaction -> T in
                        for documentSet in documentSets {
                            if let documentSet = documentSet {
                                for document in documentSet {
                                    if let file = telegramMediaFileFromApiDocument(document, altDocuments: []) {
                                        transaction.storeMediaIfNotPresent(media: file)
                                    }
                                }
                            }
                        }
                        
                        return result
                    }
                }
            }
        }
    }
}

/// `withResolvedAssociatedMessages`, or on the core path (M7b) the write at once, then what the messages reference
/// registered as follow-ups in the same transaction (`register`).
func withResolvedAssociatedMessagesOrStoringFirst<T>(storesFirst: Bool, register: ((Transaction, [StoreMessage]) -> Void)?, postbox: Postbox, source: FetchMessageHistoryHoleSource, accountPeerId: PeerId, parsedPeers: AccumulatedPeers, storeMessages: [StoreMessage], resolveThreads: Bool, _ f: @escaping (Transaction, AccumulatedPeers, [StoreMessage]) -> T) -> Signal<T, NoError> {
    if storesFirst {
        return postbox.transaction { transaction -> T in
            let result = f(transaction, parsedPeers, [])
            register?(transaction, storeMessages)
            return result
        }
    }
    return withResolvedAssociatedMessages(postbox: postbox, source: source, accountPeerId: accountPeerId, parsedPeers: parsedPeers, storeMessages: storeMessages, resolveThreads: resolveThreads, f)
}

func withResolvedAssociatedMessages<T>(postbox: Postbox, source: FetchMessageHistoryHoleSource, accountPeerId: PeerId, parsedPeers: AccumulatedPeers, storeMessages: [StoreMessage], resolveThreads: Bool, _ f: @escaping (Transaction, AccumulatedPeers, [StoreMessage]) -> T) -> Signal<T, NoError> {
    return postbox.transaction { transaction -> Signal<T, NoError> in
        var storedIds = Set<MessageId>()
        var referencedReplyIds = ReferencedReplyMessageIds()
        var referencedGeneralIds = Set<MessageId>()
        var threadIds = Set<PeerAndBoundThreadId>()
        for message in storeMessages {
            guard case let .Id(id) = message.id else {
                continue
            }
            storedIds.insert(id)
            for attribute in message.attributes {
                if let attribute = attribute as? ReplyMessageAttribute {
                    if id.namespace != Namespaces.Message.EphemeralLocal && attribute.messageId.namespace != Namespaces.Message.EphemeralLocal {
                        referencedReplyIds.add(sourceId: id, targetId: attribute.messageId)
                    }
                } else {
                    referencedGeneralIds.formUnion(attribute.associatedMessageIds)
                }
            }
            if let threadId = message.threadId {
                threadIds.insert(PeerAndBoundThreadId(peerId: id.peerId, threadId: threadId))
            }
        }
        
        let allPossiblyStoredReferencedIds = referencedGeneralIds.union(referencedReplyIds.targetIdsBySourceId.keys)
        
        let allStoredReferencedIds = transaction.filterStoredMessageIds(allPossiblyStoredReferencedIds).union(storedIds)
        
        referencedReplyIds = referencedReplyIds.subtractingStoredIds(allStoredReferencedIds)
        referencedGeneralIds.subtract(allStoredReferencedIds)
        
        if referencedReplyIds.isEmpty && referencedGeneralIds.isEmpty {
            return resolveUnknownEmojiFiles(postbox: postbox, source: source, messages: storeMessages, reactions: [], result: Void())
            |> mapToSignal { _ -> Signal<T, NoError> in
                return resolveAssociatedStories(postbox: postbox, source: source, accountPeerId: accountPeerId, messages: storeMessages, additionalPeers: parsedPeers, result: Void())
                |> mapToSignal { _ -> Signal<T, NoError> in
                    if resolveThreads && !threadIds.isEmpty {
                        return resolveForumThreads(accountPeerId: accountPeerId, postbox: postbox, source: source, additionalPeers: parsedPeers, ids: Array(threadIds))
                        |> mapToSignal { _ -> Signal<T, NoError> in
                            return postbox.transaction { transaction -> T in
                                return f(transaction, parsedPeers, [])
                            }
                        }
                    } else {
                        return postbox.transaction { transaction -> T in
                            return f(transaction, parsedPeers, [])
                        }
                    }
                }
            }
        } else {
            var signals: [Signal<(Peer, [Api.Message], [Api.Chat], [Api.User]), NoError>] = []
            for (peerId, messageIds) in messagesIdsGroupedByPeerId(referencedReplyIds) {
                if let peer = transaction.getPeer(peerId) ?? parsedPeers.get(peerId) {
                    var signal: Signal<Api.messages.Messages, MTRpcError>?
                    if peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup {
                        signal = source.request(Api.functions.messages.getMessages(id: messageIds.targetIdsBySourceId.values.map({ Api.InputMessage.inputMessageReplyTo(.init(id: $0.id)) })))
                    } else if peerId.namespace == Namespaces.Peer.CloudChannel {
                        if let inputChannel = apiInputChannel(peer) {
                            signal = source.request(Api.functions.channels.getMessages(channel: inputChannel, id: messageIds.targetIdsBySourceId.values.map({ Api.InputMessage.inputMessageReplyTo(.init(id: $0.id)) })))
                        }
                    }
                    if let signal = signal {
                        // Asked again after a transient failure until the server answers (M7b's D2 and D8; the owner,
                        // A1: both paths): a reply target this left out was never asked again. A definite answer
                        // ends it, logged.
                        signals.append(requestRetryingTransientErrorsEndingOnDefiniteAnswer(signal, logTag: "State", describe: {
                            return "referenced messages in \(peerId)"
                        })
                        |> map { result in
                            guard let result else {
                                return (peer, [], [], [])
                            }
                            switch result {
                                case let .messages(messagesData):
                                    let (messages, _, chats, users) = (messagesData.messages, messagesData.topics, messagesData.chats, messagesData.users)
                                    return (peer, messages, chats, users)
                                case let .messagesSlice(messagesSliceData):
                                    let (messages, chats, users) = (messagesSliceData.messages, messagesSliceData.chats, messagesSliceData.users)
                                    return (peer, messages, chats, users)
                                case let .channelMessages(channelMessagesData):
                                    let (messages, apiTopics, chats, users) = (channelMessagesData.messages, channelMessagesData.topics, channelMessagesData.chats, channelMessagesData.users)
                                    let _ = apiTopics
                                    return (peer, messages, chats, users)
                                case .messagesNotModified:
                                    return (peer, [], [], [])
                            }
                        })
                    }
                }
            }
            for (peerId, messageIds) in messagesIdsGroupedByPeerId(referencedGeneralIds) {
                if let peer = transaction.getPeer(peerId) ?? parsedPeers.get(peerId) {
                    var signal: Signal<Api.messages.Messages, MTRpcError>?
                    if peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup {
                        signal = source.request(Api.functions.messages.getMessages(id: messageIds.map({ Api.InputMessage.inputMessageID(.init(id: $0.id)) })))
                    } else if peerId.namespace == Namespaces.Peer.CloudChannel {
                        if let inputChannel = apiInputChannel(peer) {
                            signal = source.request(Api.functions.channels.getMessages(channel: inputChannel, id: messageIds.map({ Api.InputMessage.inputMessageID(.init(id: $0.id)) })))
                        }
                    }
                    if let signal = signal {
                        // Asked again after a transient failure until the server answers (M7b's D2 and D8; the owner,
                        // A1: both paths): a reply target this left out was never asked again. A definite answer
                        // ends it, logged.
                        signals.append(requestRetryingTransientErrorsEndingOnDefiniteAnswer(signal, logTag: "State", describe: {
                            return "referenced messages in \(peerId)"
                        })
                        |> map { result in
                            guard let result else {
                                return (peer, [], [], [])
                            }
                            switch result {
                                case let .messages(messagesData):
                                    let (messages, _, chats, users) = (messagesData.messages, messagesData.topics, messagesData.chats, messagesData.users)
                                    return (peer, messages, chats, users)
                                case let .messagesSlice(messagesSliceData):
                                    let (messages, chats, users) = (messagesSliceData.messages, messagesSliceData.chats, messagesSliceData.users)
                                    return (peer, messages, chats, users)
                                case let .channelMessages(channelMessagesData):
                                    let (messages, apiTopics, chats, users) = (channelMessagesData.messages, channelMessagesData.topics, channelMessagesData.chats, channelMessagesData.users)
                                    let _ = apiTopics
                                    return (peer, messages, chats, users)
                                case .messagesNotModified:
                                    return (peer, [], [], [])
                            }
                        })
                    }
                }
            }
            
            let fetchMessages = combineLatest(signals)
            
            return fetchMessages
            |> mapToSignal { results -> Signal<T, NoError> in
                return postbox.transaction { transaction -> Signal<T, NoError> in
                    var additionalPeers = AccumulatedPeers()
                    
                    var additionalMessages: [StoreMessage] = []
                    for (peer, messages, chats, users) in results {
                        if !messages.isEmpty {
                            for message in messages {
                                if let message = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: peer.isForumOrMonoForum) {
                                    additionalMessages.append(message)
                                }
                            }
                        }
                        additionalPeers = additionalPeers.union(with: AccumulatedPeers(transaction: transaction, chats: chats, users: users))
                    }
                    
                    let combinedMessages = storeMessages + additionalMessages
                    return resolveUnknownEmojiFiles(postbox: postbox, source: source, messages: combinedMessages, reactions: [], result: Void())
                    |> mapToSignal { _ -> Signal<T, NoError> in
                        let additionalPeers = parsedPeers.union(with: additionalPeers)
                        return resolveAssociatedStories(postbox: postbox, source: source, accountPeerId: accountPeerId, messages: storeMessages + additionalMessages, additionalPeers: additionalPeers, result: Void())
                        |> mapToSignal { _ -> Signal<T, NoError> in
                            var threadIds = Set<PeerAndBoundThreadId>()
                            for message in combinedMessages {
                                if case let .Id(id) = message.id, let threadId = message.threadId {
                                    threadIds.insert(PeerAndBoundThreadId(peerId: id.peerId, threadId: threadId))
                                }
                            }
                            
                            if resolveThreads && !threadIds.isEmpty {
                                return resolveForumThreads(accountPeerId: accountPeerId, postbox: postbox, source: source, additionalPeers: additionalPeers, ids: Array(threadIds))
                                |> mapToSignal { _ -> Signal<T, NoError> in
                                    return postbox.transaction { transaction -> T in
                                        // The reply targets fetched above are stored with the rest: dropping them
                                        // here left a forum message's reply header waiting for good.
                                        return f(transaction, additionalPeers, additionalMessages)
                                    }
                                }
                            } else {
                                return postbox.transaction { transaction -> T in
                                    return f(transaction, additionalPeers, additionalMessages)
                                }
                            }
                        }
                    }
                }
                |> switchToLatest
            }
        }
    }
    |> switchToLatest
}

enum FetchMessageHistoryHoleThreadInput: CustomStringConvertible {
    case direct(peerId: PeerId, threadId: Int64?)
    case threadFromChannel(channelMessageId: MessageId)
    
    var description: String {
        switch self {
        case let .direct(peerId, threadId):
            return "direct(\(peerId), \(String(describing: threadId))"
        case let .threadFromChannel(channelMessageId):
            return "threadFromChannel(peerId: \(channelMessageId.peerId), postId: \(channelMessageId.id)"
        }
    }
    
    func requestThreadId(accountPeerId: PeerId, peer: Peer) -> Int64? {
        switch self {
        case let .direct(peerId, threadId):
            if let channel = peer as? TelegramChannel, channel.flags.contains(.isMonoforum) {
                return nil
            }
            if let threadId = threadId, peerId != accountPeerId {
                return threadId
            } else {
                return nil
            }
        case let .threadFromChannel(channelMessageId):
            return Int64(channelMessageId.id)
        }
    }
    
    func requestSubPeerId(accountPeerId: PeerId, peer: Peer) -> PeerId? {
        switch self {
        case let .direct(peerId, threadId):
            if let threadId, peerId == accountPeerId {
                return PeerId(threadId)
            } else if let threadId, let channel = peer as? TelegramChannel, channel.flags.contains(.isMonoforum) {
                return PeerId(threadId)
            } else {
                return nil
            }
        case .threadFromChannel:
            return nil
        }
    }
}

struct FetchMessageHistoryHoleResult: Equatable {
    var removedIndices: IndexSet
    var strictRemovedIndices: IndexSet
    var actualPeerId: PeerId?
    var actualThreadId: Int64?
    var ids: [MessageId]
}

/// A history fill's request bounds: `offset_id`, `add_offset`, `max_id`, `min_id` (the limit is the fill's count). The
/// core path passes the core's (`getHistory`'s rule for every kind, H-e); the old path passes none and each kind
/// computes its own, as before.
struct HistoryFillBounds: Equatable {
    var offsetId: Int32
    var addOffset: Int32
    var maxId: Int32
    var minId: Int32
}

/// A history fill's request, built: the request, whether its answer closes the whole range (live locations), and the
/// range an empty answer closes under the kind's own bounds.
struct HistoryFillRequestBuild {
    let request: Signal<Api.messages.Messages, MTRpcError>
    let implicitelyFillHole: Bool
    let minMaxRange: ClosedRange<MessageId.Id>
}

/// A history fill's answer, parsed: its messages (with the channel's pts where it gave one), its peers, the ids it
/// holds in the fill's space, the server's position facts and its topics.
struct HistoryFillAnswer {
    let storeMessages: [StoreMessage]
    let parsedPeers: AccumulatedPeers
    let ids: [MessageId.Id]
    let fullIds: [MessageId]
    let serverCount: Int32?
    let serverOffsetIdOffset: Int32?
    let serverInexact: Bool
    let responseTopics: [Api.ForumTopic]
    /// The channel's pts the answer came with, stamped on every message it stores (`ChannelMessageStateVersionAttribute`).
    let channelPts: Int32?
}

/// Parses a history fill's answer (`fetchMessageHistoryHole`'s, unchanged), in a transaction.
func parseHistoryFillAnswer(transaction: Transaction, postbox: Postbox, result: Api.messages.Messages, accountPeerId: PeerId, peer: Peer, peerInput: FetchMessageHistoryHoleThreadInput, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace) -> HistoryFillAnswer {
    let messages: [Api.Message]
    let chats: [Api.Chat]
    let users: [Api.User]
    var channelPts: Int32?
    var serverCount: Int32?
    var serverOffsetIdOffset: Int32?
    var serverInexact = false
    var responseTopics: [Api.ForumTopic] = []
    switch result {
        case let .messages(messagesData):
            let (apiMessages, apiTopics, apiChats, apiUsers) = (messagesData.messages, messagesData.topics, messagesData.chats, messagesData.users)
            messages = apiMessages
            responseTopics = apiTopics
            chats = apiChats
            users = apiUsers
            serverCount = Int32(clamping: apiMessages.count)
        case let .messagesSlice(messagesSliceData):
            let (apiMessages, apiChats, apiUsers) = (messagesSliceData.messages, messagesSliceData.chats, messagesSliceData.users)
            messages = apiMessages
            chats = apiChats
            users = apiUsers
            serverCount = messagesSliceData.count
            serverOffsetIdOffset = messagesSliceData.offsetIdOffset
            serverInexact = (messagesSliceData.flags & (1 << 1)) != 0
        case let .channelMessages(channelMessagesData):
            let (pts, apiMessages, apiTopics, apiChats, apiUsers) = (channelMessagesData.pts, channelMessagesData.messages, channelMessagesData.topics, channelMessagesData.chats, channelMessagesData.users)
            messages = apiMessages
            responseTopics = apiTopics
            chats = apiChats
            users = apiUsers
            channelPts = pts
            serverCount = channelMessagesData.count
            serverOffsetIdOffset = channelMessagesData.offsetIdOffset
            serverInexact = (channelMessagesData.flags & (1 << 1)) != 0
        case .messagesNotModified:
            messages = []
            chats = []
            users = []
    }
    
    let parsedPeers = AccumulatedPeers(transaction: transaction, chats: chats, users: users)

    var storeMessages: [StoreMessage] = []

    if peerInput.requestThreadId(accountPeerId: accountPeerId, peer: peer) != nil {
        let messageIds = messages.compactMap { $0.id()?.id }
        Logger.shared.log("ReplyThreadOpen", "thread fill answered input=\(peerInput) ids=\(messageIds.count) min=\(String(describing: messageIds.min())) max=\(String(describing: messageIds.max())) pts=\(String(describing: channelPts)) count=\(String(describing: serverCount)) offsetIdOffset=\(String(describing: serverOffsetIdOffset))")
    }

    for message in messages {
        if let storeMessage = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: peer.isForumOrMonoForum, namespace: namespace) {
            if let channelPts = channelPts {
                var attributes = storeMessage.attributes
                attributes.append(ChannelMessageStateVersionAttribute(pts: channelPts))
                storeMessages.append(storeMessage.withUpdatedAttributes(attributes))
            } else {
                storeMessages.append(storeMessage)
            }
        }
    }
    
    let ids = storeMessages.compactMap { message -> MessageId.Id? in
        switch message.id {
        case let .Id(id):
            switch space {
            case let .tag(tag):
                if !message.tags.contains(tag) {
                    return nil
                } else {
                    return id.id
                }
            case let .customTag(customTag, regularTag):
                if let regularTag {
                    if !message.tags.contains(regularTag) {
                        return nil
                    }
                }
                if !postbox.seedConfiguration.customTagsFromAttributes(message.attributes).contains(customTag) {
                    return nil
                }
                return id.id
            case .everywhere:
                return id.id
            }
        case .Partial:
            return nil
        }
    }
    let fullIds = storeMessages.compactMap { message -> MessageId? in
        switch message.id {
        case let .Id(id):
            switch space {
            case let .tag(tag):
                if !message.tags.contains(tag) {
                    return nil
                } else {
                    return id
                }
            case let .customTag(customTag, regularTag):
                if let regularTag {
                    if !message.tags.contains(regularTag) {
                        return nil
                    }
                }
                if !postbox.seedConfiguration.customTagsFromAttributes(message.attributes).contains(customTag) {
                    return nil
                }
                return id
            case .everywhere:
                return id
            }
        case .Partial:
            return nil
        }
    }
    
    return HistoryFillAnswer(storeMessages: storeMessages, parsedPeers: parsedPeers, ids: ids, fullIds: fullIds, serverCount: serverCount, serverOffsetIdOffset: serverOffsetIdOffset, serverInexact: serverInexact, responseTopics: responseTopics, channelPts: channelPts)
}

/// What a history fill's answer fills (`fetchMessageHistoryHole`'s `filledRange`, unchanged), from the answer alone:
/// the range, and the indices it holds strictly.
func historyFillFilledRange(answer: HistoryFillAnswer, accountPeerId: PeerId, peer: Peer, peerInput: FetchMessageHistoryHoleThreadInput, namespace: MessageId.Namespace, direction: MessageHistoryViewRelativeHoleDirection, space: MessageHistoryHoleOperationSpace, count: Int, minMaxRange: ClosedRange<MessageId.Id>, implicitelyFillHole: Bool) -> (ClosedRange<MessageId.Id>, IndexSet) {
    let ids = answer.ids
    let serverCount = answer.serverCount
    let serverOffsetIdOffset = answer.serverOffsetIdOffset
    let serverInexact = answer.serverInexact
    var filledRange: ClosedRange<MessageId.Id>
    var strictFilledIndices: IndexSet
    if ids.count == 0 || implicitelyFillHole {
        filledRange = minMaxRange
        strictFilledIndices = IndexSet()
    } else {
        let messageRange = ids.min()! ... ids.max()!
        switch direction {
        case let .aroundId(aroundId):
            // The server's position facts behind aroundHoleFillRange were measured for
            // messages.getHistory on a channel (no thread, the everywhere space, the Cloud
            // namespace); every other request shape keeps the fetched span until traced.
            var inferredRange: ClosedRange<MessageId.Id>?
            if case let .direct(_, directThreadId) = peerInput, directThreadId == nil, case .everywhere = space, namespace == Namespaces.Message.Cloud {
                inferredRange = aroundHoleFillRange(anchorId: aroundId.id, ids: ids, totalCount: serverCount, offsetIdOffset: serverOffsetIdOffset, inexact: serverInexact)
            }
            filledRange = inferredRange ?? (min(aroundId.id, messageRange.lowerBound) ... max(aroundId.id, messageRange.upperBound))
            strictFilledIndices = IndexSet(integersIn: Int(min(aroundId.id, messageRange.lowerBound)) ... Int(max(aroundId.id, messageRange.upperBound)))
            var shouldFillAround = false
            if peerInput.requestThreadId(accountPeerId: accountPeerId, peer: peer) != nil || peerInput.requestSubPeerId(accountPeerId: accountPeerId, peer: peer) != nil {
                shouldFillAround = true
            }
            if case .customTag = space {
                shouldFillAround = true
            }
            
            if shouldFillAround {
                if ids.count <= count / 2 - 1 {
                    filledRange = minMaxRange
                }
            }
        case let .range(start, end):
            if start.id <= end.id {
                let minBound = start.id
                let maxBound = messageRange.upperBound
                filledRange = min(minBound, maxBound) ... max(minBound, maxBound)
                
                var maxStrictIndex = max(minBound, maxBound)
                maxStrictIndex = min(maxStrictIndex, messageRange.upperBound)
                strictFilledIndices = IndexSet(integersIn: Int(min(minBound, maxBound)) ... Int(maxStrictIndex))
            } else {
                let minBound = messageRange.lowerBound
                let maxBound = start.id
                filledRange = min(minBound, maxBound) ... max(minBound, maxBound)
                
                var maxStrictIndex = max(minBound, maxBound)
                maxStrictIndex = min(maxStrictIndex, messageRange.upperBound)
                strictFilledIndices = IndexSet(integersIn: Int(min(minBound, maxBound)) ... Int(maxStrictIndex))
            }
        }
    }
    
    return (filledRange, strictFilledIndices)
}

/// The newest id a fill's space proves (I-2's measure of what happened while a fill was in flight): its newest stored
/// message by id (Postbox's `getMessageHistorySpaceNewestId`: a space keyed by date, all but the main history, puts an
/// imported message's old date below newer ids, so its newest by date may be lower: Task 8 of the C4a.2 plan), or the
/// highest of the raises that outlive their pages when higher: the chat's anchor (another fill's raise to the top, whose
/// page may be deleted since) and, in a thread's own space, the thread's fill mark (another fill of the thread raised it
/// over comments it left under the thread's hole, its page perhaps deleted since:
/// `testAThreadsFillMarkOverADeletedPageLeavesNoCommentUnheld`). A custom tag's space as any other (P4 of the C4a.2 plan:
/// the Lean history model holds its fills to I-2 as a thread's).
func historyFillSpaceProvenTop(transaction: Transaction, peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace) -> MessageId.Id? {
    var raised: MessageId.Id?
    if namespace == Namespaces.Message.Cloud, let anchor = historyAnchorId(transaction: transaction, peerId: peerId) {
        raised = anchor
    }
    if let threadId, case .everywhere = space, let mark = transaction.getMessageHistoryThreadFillMark(peerId: peerId, threadId: threadId, namespace: namespace), mark < Int32.max {
        raised = max(raised ?? mark, mark)
    }
    // Exact above the raises, which is all the maximum below needs.
    let newest = transaction.getMessageHistorySpaceNewestId(peerId: peerId, threadId: threadId, namespace: namespace, space: space, floor: raised ?? 0)
    if let newest, let raised {
        return max(newest, raised)
    }
    return newest ?? raised
}

/// The holes a fill keeps below a newer message stored while it was in flight (the no-hidden-gap design, rule 31's R2):
/// its answer knows nothing above its own newest message of what was made after it. With the newest id its space proves
/// (`historyFillSpaceProvenTop`) risen above that one since the fill went out (above `newestAtSend`: a message stored out
/// of order, as a chat-list page's or a counter confirmation's top, another fill's page, or that fill's raise of the
/// anchor to the top, its page deleted since), whatever of its closed range lay under a hole of the space between them
/// stays one: an id there under no hole is stored already (delivered in order, say), so the fill holes nothing that was
/// not (two fills of one chat's top in flight on the old path, the preloader's and the view's:
/// `testAFillAnsweredBeforeAnotherFillsPageKeepsTheHoleBelowIt`,
/// `testAFillAnsweredBeforeAnotherFillsRaiseKeepsTheHoleBelowTheAnchor`). An empty answer knows nothing above its closed
/// range's lower bound, as if its newest message were just below it. A newest id proven before the fill went out keeps
/// nothing: the answer was taken after it, so it saw every id below it (a fill below it answered empty closes).
func historyFillHolesKeptBelowNewerStore(transaction: Transaction, peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, answerIds: [MessageId.Id], closedRange: ClosedRange<MessageId.Id>, newestAtSend: MessageId.Id?) -> IndexSet {
    let answerTop = answerIds.max() ?? (closedRange.lowerBound - 1)
    guard let newest = historyFillSpaceProvenTop(transaction: transaction, peerId: peerId, threadId: threadId, namespace: namespace, space: space), newest > (newestAtSend ?? 0), newest > answerTop + 1 else {
        return IndexSet()
    }
    let lower = max(answerTop + 1, closedRange.lowerBound)
    let upper = min(newest - 1, closedRange.upperBound)
    guard lower <= upper else {
        return IndexSet()
    }
    let holeSpace: MessageHistoryHoleSpace
    switch space {
    case .everywhere:
        holeSpace = .everywhere
    case let .tag(tag):
        holeSpace = .tag(tag)
    case let .customTag(customTag, regularTag):
        return transaction.getCustomTagHoles(peerId: peerId, threadId: threadId, namespace: namespace, tag: customTag, regularTag: regularTag, in: lower ... upper)
    }
    return transaction.getHoles(peerId: peerId, threadId: threadId, namespace: namespace, space: holeSpace, in: lower ... upper)
}

/// A history fill's write (`fetchMessageHistoryHole`'s, unchanged): the store that, given the confirmation of the
/// stored messages the answer left out (if any), stores the answer, applies the confirmation, closes `closedRange`, and
/// fetches what the stored messages reference. Made in a transaction after the answer arrived; its signal writes later.
/// `writeGuard` (the core path's) runs first in the write's transaction: false writes nothing and the store is nil.
/// `movedByAnotherProcess` (the old path's) runs before anything else there: true writes nothing, likewise; the core path
/// counts it among the gaps its guards read.
func historyFillStore(transaction: Transaction, postbox: Postbox, source: FetchMessageHistoryHoleSource, accountPeerId: PeerId, peer: Peer, peerInput: FetchMessageHistoryHoleThreadInput, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, answer: HistoryFillAnswer, filledRange: ClosedRange<MessageId.Id>, closedRange: ClosedRange<MessageId.Id>, closedStrictFilledIndices: IndexSet, reconciliation: HistoryFillReconciliation?, sentAt: Double, answeredAt: Double, newestAtSend: MessageId.Id?, pendingReferences: PendingMessageReferences?, writeGuard: ((Transaction) -> Bool)? = nil, provedGuard: ProvedFillGuard? = nil, movedByAnotherProcess: ((Transaction) -> Bool)? = nil, oldPath: Bool = false, registerReferences: ((Transaction, [StoreMessage]) -> Void)? = nil) -> (StoredMessageConfirmation?) -> Signal<FetchMessageHistoryHoleResult?, NoError> {
    let storeMessages = answer.storeMessages
    let parsedPeers = answer.parsedPeers
    let ids = answer.ids
    let fullIds = answer.fullIds
    let responseTopics = answer.responseTopics
    /// Stores the fetched messages, applies the confirmation of the stored messages the answer
    /// left out, closes the hole and reports what was filled. `peers` is what `store` built
    /// from the answer's and the confirmation's peers.
    let storeAndCloseHole: (Transaction, StoredMessageConfirmation?, AccumulatedPeers) -> FetchMessageHistoryHoleResult? = { transaction, confirmation, peers in
        if let movedByAnotherProcess, movedByAnotherProcess(transaction) {
            return nil
        }
        // The core path's guard (`syncCoreHistoryCommit`), in the write's own transaction: when it fails nothing is written.
        // Under the proved writes (`ProvedHistoryWrites.lean`) the proved write decides instead, from the guard's facts
        // (`provedFillDecide`): a gap since the send, raced or stale, as `writeFill` decides it.
        var provedDecided: ProvedFillDecided?
        if let provedGuard, case let .direct(_, threadId) = peerInput, namespace == Namespaces.Message.Cloud {
            guard let decided = provedFillDecide(transaction: transaction, guard: provedGuard, threadId: threadId, space: space, answerIds: ids, filledRange: filledRange, closedRange: closedRange, confirmed: confirmation != nil, newestAtSend: newestAtSend) else {
                return nil
            }
            provedDecided = decided
        } else if oldPath, ProvedHistoryWrites.current == .lean, case let .direct(_, threadId) = peerInput, namespace == Namespaces.Message.Cloud {
            // The old path's fill (C4b.2b): no guard, the proved write's steps all the same (`provedFillUnguarded`).
            // A fill that confirmed re-holes what its close left of the filled range, in any space, as the Swift below
            // does (a live location's or a custom tag's too, which `historyFillReconciles` leaves out).
            provedDecided = provedFillUnguarded(threadId: threadId, space: space, reconciles: historyFillReconciles(peerInput: peerInput, namespace: namespace, space: space) || confirmation != nil, candidates: reconciliation?.plan.batch, answerIds: ids, filledRange: filledRange, closedRange: closedRange, confirmed: confirmation != nil, newestAtSend: newestAtSend)
        } else if let writeGuard, !writeGuard(transaction) {
            return nil
        }
        // An answer older than the record of recent deletions keeps one (its confirmation, or a
        // forum's thread resolution, retried for longer) may predate a deletion the record has
        // already forgotten: the fill stores none of it, closes nothing and reports nothing, so its
        // caller asks again (FetchedAnswerAge, HistoryFillReconciliation.swift). Its confirmation is
        // applied all the same, as the account reset and the chat-list fill apply theirs: it touches
        // only messages still at the version they were read at, so it is safe at any age, and the
        // next attempt does not confirm again what it settled.
        if FetchedAnswerAge.isTooOldToStore(answeredAt: answeredAt) {
            var confirmationNote = ""
            if let confirmation = confirmation, let reconciliation = reconciliation {
                let deletedIds = applyStoredMessageConfirmation(transaction: transaction, accountPeerId: accountPeerId, mediaBox: postbox.mediaBox, confirmation: confirmation, versions: reconciliation.versions)
                confirmationNote = ", applying only its confirmation (\(deletedIds.count) deleted)"
            }
            Logger.shared.log("fetchMessageHistoryHole", "fetch for \(peerInput) space \(space): the answer is \(Int(FetchedAnswerAge.now() - answeredAt)) s old, older than the record of recent deletions keeps one; storing none of it\(confirmationNote)")
            return nil
        }
        // No fill stores an answer message deleted in the last few minutes: its request, and a
        // confirmation, were in flight meanwhile, so the answer can predate the deletion (owner
        // decision D2, HistoryFillReconciliation.swift), and none older than an edit the replay
        // received since the request went out: that edit is stored in its place (owner decision
        // 2026-10-25). A fill that waited for a confirmation also leaves alone what was written again
        // meanwhile; every other fill stores the rest of its answer.
        let answerNotDeleted = fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: storeMessages, logTag: "fetchMessageHistoryHole", logPrefix: "fetch for \(peerInput) space \(space)")
        let answerCurrent = fetchedMessagesWithRecentEdits(transaction: transaction, messages: answerNotDeleted, since: sentAt, logTag: "fetchMessageHistoryHole", logPrefix: "fetch for \(peerInput) space \(space)")
        let answerToStore: [StoreMessage]
        if confirmation != nil, let reconciliation = reconciliation {
            answerToStore = historyFillAnswerToStore(transaction: transaction, storeMessages: answerCurrent, answerVersions: reconciliation.answerVersions)
        } else {
            answerToStore = answerCurrent
        }
        var reopenedIds: [MessageId] = []
        var keptBelowNewer = IndexSet()
        if let provedDecided, case let .direct(peerId, threadId) = peerInput {
            let written = provedFillApply(transaction: transaction, postbox: postbox, accountPeerId: accountPeerId, peerId: peerId, threadId: threadId, space: space, decided: provedDecided, answerIds: ids, answerToStore: answerToStore, confirmation: confirmation, reconciliation: reconciliation, newestAtSend: newestAtSend)
            reopenedIds = written.reopenedIds
            keptBelowNewer = written.keptBelowNewer
        } else {
        // The page is stored as a fill of its own space over what it closes (the no-hidden-gap design's R2 for fills): its
        // own space gets no hole below it, since the fill closes its own holes; a main fill holes the other spaces only
        // below its closed range, any other fill holes the main history and its messages' other spaces below each of them.
        // A comment thread fetched by its channel post (`.threadFromChannel`) closes no hole, so it proves nothing in its
        // own space and stores as any other store does.
        let location: AddMessagesLocation
        switch peerInput {
        case let .direct(_, threadId):
            location = .Fill(space, threadId: threadId, range: closedRange)
        case .threadFromChannel:
            location = .Random
        }
        let _ = transaction.addMessages(answerToStore, location: location)

        // A candidate the server answered as gone but written again while the confirmation was in
        // flight is left stored: the newer write wins (`applyStoredMessageConfirmation`). It is not
        // confirmed either, so the hole is opened again over it alone, and the next fill that reaches
        // it asks again; closing over it would show a message the server says is gone for good.
        if let confirmation = confirmation, let reconciliation = reconciliation {
            applyStoredMessageConfirmation(transaction: transaction, accountPeerId: accountPeerId, mediaBox: postbox.mediaBox, confirmation: confirmation, versions: reconciliation.versions)
            reopenedIds = transaction.filterStoredMessageIds(confirmation.missing).filter { closedRange.contains($0.id) }.sorted()
        }

        // The holes kept below a newer message stored while the fill was in flight: the close skips them.
        switch peerInput {
        case let .direct(peerId, threadId):
            keptBelowNewer = historyFillHolesKeptBelowNewerStore(transaction: transaction, peerId: peerId, threadId: threadId, namespace: namespace, space: space, answerIds: ids, closedRange: closedRange, newestAtSend: newestAtSend)
            let closed = IndexSet(integersIn: Int(closedRange.lowerBound) ... Int(closedRange.upperBound)).subtracting(keptBelowNewer)
            for part in closed.rangeView {
                transaction.closeHistoryRange(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: Int32(part.lowerBound) ... Int32(part.upperBound - 1))
            }
            if !keptBelowNewer.isEmpty {
                Logger.shared.log("fetchMessageHistoryHole", "fetch for \(peerInput) space \(space): \(keptBelowNewer.rangeView.map { $0.lowerBound ... ($0.upperBound - 1) }) stays a hole below a newer message stored while the fill was in flight")
            }
            if let threadId, case .everywhere = space, namespace == Namespaces.Message.Cloud {
                raiseHistoryThreadFillMark(transaction: transaction, peerId: peerId, threadId: threadId, closed: closed, answerIds: ids)
            }
            // What a partial close leaves of the filled range holds candidates not yet confirmed.
            // It is a hole afterwards, also where it was none: an earlier fill may have closed part
            // of it over messages the server has since deleted (one held across a cleared history,
            // truth seed 361), and only a fill that reaches them again confirms them.
            if confirmation != nil {
                if filledRange.lowerBound < closedRange.lowerBound {
                    transaction.addHole(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: filledRange.lowerBound ... (closedRange.lowerBound - 1))
                }
                if closedRange.upperBound < filledRange.upperBound {
                    transaction.addHole(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: (closedRange.upperBound + 1) ... filledRange.upperBound)
                }
            }
            for id in reopenedIds {
                transaction.addHole(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: id.id ... id.id)
            }
            if !reopenedIds.isEmpty {
                Logger.shared.log("fetchMessageHistoryHole", "fetch for \(peerInput) space \(space): \(reopenedIds) answered as gone but written again meanwhile; left stored under a hole")
            }
        case .threadFromChannel:
            break
        }
        
        // A fill that reached the top of a channel's history knows everything below the newest message it stored is
        // stored or under a hole of the main history, which goes into every space before the anchor every space shares
        // passes it (the no-hidden-gap design's R1, `raiseHistoryAnchorOverMainHoles`): it raises the anchor there (raise
        // only), so the poll's next too-long answer seeds its gap hole from it; a stale one re-covered a range the fill
        // had closed (measured 2026-10-13). Not to its answer's newest: one deleted since is not stored, and below it may lie a message
        // neither this fill nor another closing meanwhile stored, under no hole once the anchor stands above it.
        // Any other main fill may have raised Postbox's anchor to just below its lowest hole, which the channel's
        // state mirrors. A state is never made up here: its pts is the poll's to set.
        if case let .direct(peerId, threadId) = peerInput, threadId == nil, case .everywhere = space, namespace == Namespaces.Message.Cloud, peerId.namespace == Namespaces.Peer.CloudChannel {
            let newestStored = answerToStore.compactMap { message -> MessageId.Id? in
                if case let .Id(id) = message.id, id.peerId == peerId, id.namespace == Namespaces.Message.Cloud {
                    return id.id
                }
                return nil
            }.max()
            if filledRange.upperBound == Int32.max - 1, let maxId = newestStored {
                raiseHistoryAnchorOverMainHoles(transaction: transaction, peerId: peerId, to: maxId)
            } else {
                syncChannelAnchorMirror(transaction: transaction, peerId: peerId)
            }
        }
        }
        // A sent message kept for its Cloud id takes it once the fill closed what lay before it (R6).
        if case .direct(_, nil) = peerInput, case .everywhere = space, namespace == Namespaces.Message.Cloud {
            applyDeferredCloudIds(transaction: transaction)
        }

        updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: peers)

        var removedIndices = IndexSet(integersIn: Int(closedRange.lowerBound) ... Int(closedRange.upperBound))
        var strictRemovedIndices = closedStrictFilledIndices
        for id in reopenedIds {
            removedIndices.remove(Int(id.id))
            strictRemovedIndices.remove(Int(id.id))
        }
        removedIndices.subtract(keptBelowNewer)
        strictRemovedIndices.subtract(keptBelowNewer)
        return FetchMessageHistoryHoleResult(
            removedIndices: removedIndices,
            strictRemovedIndices: strictRemovedIndices,
            actualPeerId: storeMessages.first?.id.peerId,
            actualThreadId: storeMessages.first?.threadId,
            ids: fullIds
        )
    }
    
    /// What the stored messages reference that is not stored: reply targets (other than a forum
    /// message's own topic root, which never draws as a header) and stories, in their media or in a
    /// reply header (`replyStoryIds`, which the associated-message resolution does not fetch), and
    /// the messages referencing any of them (`sourceIds`), which draw them as loading and are redrawn
    /// when the follow-up ends.
    struct MissingReferences {
        var sourceIds = Set<MessageId>()
        var replyStoryIds = Set<StoryId>()
        /// Rich messages with a custom emoji whose file is not stored. Their previews (chat list,
        /// reply headers) read the files from the stored media (`RichTextMessageAttribute
        /// .associatedMediaIds`) and draw such an emoji as its alt text, so they are redrawn too when
        /// the follow-up, which fetches the files, ends. Nothing draws as loading for them.
        var emojiSourceIds = Set<MessageId>()
    }
    let missingReferences: (Transaction) -> MissingReferences = { transaction in
        var storedIds = Set<MessageId>()
        for message in storeMessages {
            if case let .Id(id) = message.id {
                storedIds.insert(id)
            }
        }
        var targetsBySource: [MessageId: [MessageId]] = [:]
        var storiesBySource: [MessageId: [StoryId]] = [:]
        var candidateTargets = Set<MessageId>()
        var mediaStoryIds = Set<StoryId>()
        var attributeStoryIds = Set<StoryId>()
        var emojiFileIdsBySource: [MessageId: [Int64]] = [:]
        for message in storeMessages {
            guard case let .Id(id) = message.id else {
                continue
            }
            for attribute in message.attributes {
                if let attribute = attribute as? RichTextMessageAttribute {
                    let fileIds = attribute.associatedMediaIds.map(\.id)
                    if !fileIds.isEmpty {
                        emojiFileIdsBySource[id, default: []].append(contentsOf: fileIds)
                    }
                }
                let targets = pendingReplyTargets(replyTargets: attribute.associatedMessageIds, messageThreadId: message.threadId, peerIsForum: peer.isForumOrMonoForum).filter { !storedIds.contains($0) }
                if !targets.isEmpty {
                    targetsBySource[id, default: []].append(contentsOf: targets)
                    candidateTargets.formUnion(targets)
                }
                if !attribute.associatedStoryIds.isEmpty {
                    storiesBySource[id, default: []].append(contentsOf: attribute.associatedStoryIds)
                    attributeStoryIds.formUnion(attribute.associatedStoryIds)
                }
            }
            for media in message.media where !media.storyIds.isEmpty {
                storiesBySource[id, default: []].append(contentsOf: media.storyIds)
                mediaStoryIds.formUnion(media.storyIds)
            }
        }
        let missingTargets = candidateTargets.subtracting(transaction.filterStoredMessageIds(candidateTargets))
        var missingStories = Set<StoryId>()
        for id in mediaStoryIds.union(attributeStoryIds) where transaction.getStory(id: id) == nil {
            missingStories.insert(id)
        }
        
        var result = MissingReferences()
        result.replyStoryIds = missingStories.subtracting(mediaStoryIds)
        for (id, targets) in targetsBySource where targets.contains(where: { missingTargets.contains($0) }) {
            result.sourceIds.insert(id)
        }
        for (id, stories) in storiesBySource where stories.contains(where: { missingStories.contains($0) }) {
            result.sourceIds.insert(id)
        }
        if !emojiFileIdsBySource.isEmpty {
            let missingEmojiFileIds = transaction.filterStoredMediaIds(namespace: Namespaces.Media.CloudFile, ids: Set(emojiFileIdsBySource.values.joined()))
            for (id, fileIds) in emojiFileIdsBySource where fileIds.contains(where: { missingEmojiFileIds.contains($0) }) {
                result.emojiSourceIds.insert(id)
            }
        }
        return result
    }
    
    /// Stores what the follow-up fetched (reply targets and their peers). A reply target deleted
    /// while the fill ran stays deleted (owner decision D2, HistoryFillReconciliation.swift); one
    /// edited since `since`, when its requests went out, is stored as its edit.
    let storeReferencedData: (Transaction, AccumulatedPeers, [StoreMessage], Double) -> Void = { transaction, additionalParsedPeers, fetchedAdditionalMessages, since in
        let additionalMessages = fetchedMessagesWithRecentEdits(transaction: transaction, messages: fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: fetchedAdditionalMessages, logTag: "fetchMessageHistoryHole", logPrefix: "fetch for \(peerInput) space \(space), follow-up"), since: since, logTag: "fetchMessageHistoryHole", logPrefix: "fetch for \(peerInput) space \(space), follow-up")
        let _ = transaction.addMessages(additionalMessages, location: .Random)
        updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: additionalParsedPeers)
    }
    
    /// Redraws the messages that referenced something missing, found or not: each is rewritten from
    /// its current row, which loses nothing written since and always counts as an update (a view
    /// watches its own chat only, and a skeleton drawn meanwhile must end).
    let redrawMessages: (Transaction, Set<MessageId>) -> Void = { transaction, ids in
        for id in ids {
            transaction.updateMessage(id, update: { current in
                return .update(storeMessageRewritingCurrent(current))
            })
        }
    }
    
    // Topic headers read a message's thread info while drawing: a forum fill holding a message of a
    // topic whose info is not stored resolves before it stores. The answer's own topics count; they
    // are stored with the messages, since a topic's info does not survive a commit without one of
    // its messages (MessageThreadIndexTable.replay). A bot forum's fill does both: its confirmation, if
    // any, is applied in the same write, before or after the topics are resolved.
    var storesFirst = true
    var answerTopics: [Int64: Api.ForumTopic] = [:]
    if peer.isForumOrMonoForum {
        for topic in responseTopics {
            if case let .forumTopic(forumTopicData) = topic {
                answerTopics[Int64(forumTopicData.id)] = topic
            }
        }
        var fetchedThreadIds = Set<Int64>()
        var storedThreadIds = Set<Int64>()
        for message in storeMessages {
            guard case let .Id(id) = message.id, let threadId = message.threadId else {
                continue
            }
            fetchedThreadIds.insert(threadId)
            if transaction.getMessageHistoryThreadInfo(peerId: id.peerId, threadId: threadId) != nil {
                storedThreadIds.insert(threadId)
            }
        }
        storesFirst = forumFillStoresFirst(fetchedThreadIds: fetchedThreadIds, storedThreadIds: storedThreadIds, answerThreadIds: Set(answerTopics.keys))
        Logger.shared.log("ReplyThreadOpen", "forum fill responseTopics=\(answerTopics.count) threads=\(fetchedThreadIds.count) unknownThreads=\(fetchedThreadIds.subtracting(storedThreadIds).count) storesFirst=\(storesFirst)")
    }

    /// Stores what was fetched (applying `confirmation`, if any), then what it references.
    let store: (StoredMessageConfirmation?) -> Signal<FetchMessageHistoryHoleResult?, NoError> = { confirmation in
        // The confirmation answered after the fill's own request: where both carry a peer,
        // its copy is the newer one and wins, except that a min copy never replaces a full
        // copy (owner decision D3, AccumulatedPeersFullCopies.swift). Every write of the
        // fill's peers uses this one set, the follow-up's later transactions included, so the
        // older copy is never written over the newer one.
        let peers = confirmation.map { parsedPeers.unionKeepingFullCopies(with: $0.peers) } ?? parsedPeers
        if !storesFirst {
            return withResolvedAssociatedMessages(postbox: postbox, source: source, accountPeerId: accountPeerId, parsedPeers: peers, storeMessages: storeMessages, resolveThreads: true, { transaction, additionalParsedPeers, additionalMessages -> FetchMessageHistoryHoleResult? in
                // Nil when the answer was too old to store: what it references is not stored either.
                guard let result = storeAndCloseHole(transaction, confirmation, peers) else {
                    return nil
                }
                // Its requests went out after the fill's own, so `sentAt` is earlier than them, which
                // is safe (`fetchedMessagesWithRecentEdits`).
                storeReferencedData(transaction, additionalParsedPeers, additionalMessages, sentAt)
                return result
            })
        }
        /// The follow-up: fetches what the stored messages reference and stores it. Its answers are
        /// stored only while none can be older than the record of recent deletions keeps one, timed
        /// from its start (FetchedAnswerAge); otherwise it stores nothing and starts again, so it
        /// neither gives up nor stores an answer that can predate a forgotten deletion.
        func referencedDataFollowUp() -> Signal<Void, NoError> {
            let followUpStartedAt = FetchedAnswerAge.now()
            return withResolvedAssociatedMessages(postbox: postbox, source: source, accountPeerId: accountPeerId, parsedPeers: peers, storeMessages: storeMessages, resolveThreads: peer.isForumOrMonoForum, { transaction, additionalParsedPeers, additionalMessages -> Bool in
                if FetchedAnswerAge.isTooOldToStore(answeredAt: followUpStartedAt) {
                    return false
                }
                storeReferencedData(transaction, additionalParsedPeers, additionalMessages, followUpStartedAt)
                return true
            })
            |> mapToSignal { stored -> Signal<Void, NoError> in
                if stored {
                    return .single(Void())
                }
                Logger.shared.log("fetchMessageHistoryHole", "fetch for \(peerInput) space \(space): the follow-up's answers are older than the record of recent deletions keeps one; storing none of them and fetching them again")
                return referencedDataFollowUp()
            }
        }
        // The view loads after one round trip; what the messages reference follows, registered
        // meanwhile so the view draws it as loading.
        return postbox.transaction { transaction -> FetchMessageHistoryHoleResult? in
            // Nil when the answer was too old to store (only its confirmation was applied): none of
            // it was stored to follow up on.
            guard let result = storeAndCloseHole(transaction, confirmation, peers) else {
                return nil
            }
            var storedAnswerTopics = 0
            for (threadId, topic) in answerTopics where transaction.getMessageHistoryThreadInfo(peerId: peer.id, threadId: threadId) == nil {
                storeFetchedForumTopic(transaction: transaction, peerId: peer.id, topic: topic, answerPts: nil)
                storedAnswerTopics += 1
            }
            if let registerReferences {
                // The core path (M7b, A8): what the messages reference is a persisted follow-up of the reference
                // follow-ups' machine, registered (and drawn as loading) in this transaction; no follow-up here.
                registerReferences(transaction, storeMessages)
                return result
            }
            let missing = missingReferences(transaction)
            let registration = pendingReferences?.register(sourceIds: missing.sourceIds)
            if !missing.sourceIds.isEmpty || !missing.emojiSourceIds.isEmpty || storedAnswerTopics != 0 {
                Logger.shared.log("ReplyThreadOpen", "fill stored answerTopics=\(storedAnswerTopics) waiting messages=\(missing.sourceIds.count) replyStories=\(missing.replyStoryIds.count) emojiWaiting=\(missing.emojiSourceIds.count) registered=\(registration != nil)")
            }
            // The rich messages waiting for emoji files are redrawn with the rest but not registered:
            // they draw alt text meanwhile, not a skeleton.
            let redrawnIds = missing.sourceIds.union(missing.emojiSourceIds)

            // Started here, not after this transaction's result is delivered: a fill disposed in
            // between (ReplyThreadHistory disposes one as soon as the thread's hole changes, which
            // this transaction just did) must still fetch what its messages reference and release
            // what it registered.
            let replyStories: Signal<Void, NoError>
            if missing.replyStoryIds.isEmpty {
                replyStories = .single(Void())
            } else {
                replyStories = resolveStories(postbox: postbox, source: source, accountPeerId: accountPeerId, storyIds: missing.replyStoryIds, additionalPeers: peers, result: Void())
            }
            let _ = (combineLatest(replyStories, referencedDataFollowUp())
            |> take(1)
            |> mapToSignal { _ -> Signal<Void, NoError> in
                return postbox.transaction { transaction -> Void in
                    if let registration {
                        pendingReferences?.release(registration)
                    }
                    redrawMessages(transaction, redrawnIds)
                }
            }).startStandalone()

            return result
        }
    }
    return store
}

/// The request of a history fill of `space` (`fetchMessageHistoryHole`'s kinds), with the core's bounds when given. Nil
/// when it cannot be built (a sub-peer not stored, a custom tag's filter unknown): the old path then waits for ever, the
/// core path answers `unavailable`.
func historyFillRequest(accountPeerId: PeerId, source: FetchMessageHistoryHoleSource, peer: Peer, inputPeer: Api.InputPeer, subPeer: Peer?, hash: Int64, peerInput: FetchMessageHistoryHoleThreadInput, direction: MessageHistoryViewRelativeHoleDirection, space: MessageHistoryHoleOperationSpace, count: Int, coreBounds: HistoryFillBounds?) -> HistoryFillRequestBuild? {
    let request: Signal<Api.messages.Messages, MTRpcError>
    var implicitelyFillHole = false
    let minMaxRange: ClosedRange<MessageId.Id>
    
    
    switch space {
    case .everywhere:
        if let requestThreadId = peerInput.requestThreadId(accountPeerId: accountPeerId, peer: peer) {
            var offsetId: Int32
            var addOffset: Int32
            let selectedLimit = count
            var maxId: Int32
            var minId: Int32
            
            switch direction {
            case let .range(start, end):
                if start.id <= end.id {
                    offsetId = start.id <= 1 ? 1 : (start.id - 1)
                    addOffset = Int32(-selectedLimit)
                    maxId = end.id
                    minId = start.id - 1
                    
                    let rangeStartId = start.id
                    let rangeEndId = min(end.id, Int32.max - 1)
                    if rangeStartId <= rangeEndId {
                        minMaxRange = rangeStartId ... rangeEndId
                    } else {
                        minMaxRange = rangeStartId ... rangeStartId
                        assertionFailure()
                    }
                } else {
                    offsetId = start.id == Int32.max ? start.id : (start.id + 1)
                    addOffset = 0
                    maxId = start.id == Int32.max ? start.id : (start.id + 1)
                    minId = end.id
                    
                    let rangeStartId = end.id
                    let rangeEndId = min(start.id, Int32.max - 1)
                    if rangeStartId <= rangeEndId {
                        minMaxRange = rangeStartId ... rangeEndId
                    } else {
                        minMaxRange = rangeStartId ... rangeStartId
                        assertionFailure()
                    }
                }
            case let .aroundId(id):
                offsetId = id.id
                addOffset = Int32(-selectedLimit / 2)
                maxId = Int32.max
                minId = 1
                
                minMaxRange = 1 ... (Int32.max - 1)
            }
            
            if let coreBounds {
                offsetId = coreBounds.offsetId
                addOffset = coreBounds.addOffset
                maxId = coreBounds.maxId
                minId = coreBounds.minId
            }
            request = source.request(Api.functions.messages.getReplies(peer: inputPeer, msgId: Int32(clamping: requestThreadId), offsetId: offsetId, offsetDate: 0, addOffset: addOffset, limit: Int32(selectedLimit), maxId: maxId, minId: minId, hash: hash))
        } else if let subPeerId = peerInput.requestSubPeerId(accountPeerId: accountPeerId, peer: peer) {
            guard let subPeer, subPeer.id == subPeerId, let inputSubPeer = apiInputPeer(subPeer) else {
                Logger.shared.log("fetchMessageHistoryHole", "subPeer not available")
                return nil
            }
            
            var offsetId: Int32
            var addOffset: Int32
            let selectedLimit = count
            var maxId: Int32
            var minId: Int32
            
            switch direction {
            case let .range(start, end):
                if start.id <= end.id {
                    offsetId = start.id <= 1 ? 1 : (start.id - 1)
                    addOffset = Int32(-selectedLimit)
                    maxId = end.id
                    minId = start.id - 1
                    
                    let rangeStartId = start.id
                    let rangeEndId = min(end.id, Int32.max - 1)
                    if rangeStartId <= rangeEndId {
                        minMaxRange = rangeStartId ... rangeEndId
                    } else {
                        minMaxRange = rangeStartId ... rangeStartId
                        assertionFailure()
                    }
                } else {
                    offsetId = start.id == Int32.max ? start.id : (start.id + 1)
                    addOffset = 0
                    maxId = start.id == Int32.max ? start.id : (start.id + 1)
                    minId = end.id
                    
                    let rangeStartId = end.id
                    let rangeEndId = min(start.id, Int32.max - 1)
                    if rangeStartId <= rangeEndId {
                        minMaxRange = rangeStartId ... rangeEndId
                    } else {
                        minMaxRange = rangeStartId ... rangeStartId
                        assertionFailure()
                    }
                }
            case let .aroundId(id):
                offsetId = id.id
                addOffset = Int32(-selectedLimit / 2)
                maxId = Int32.max
                minId = 1
                
                minMaxRange = 1 ... (Int32.max - 1)
            }
            
            var getSavedHistoryFlags: Int32 = 0
            var parentPeer: Api.InputPeer?
            if peer.id != accountPeerId {
                getSavedHistoryFlags |= 1 << 0
                parentPeer = inputPeer
            }
            
            if let coreBounds {
                offsetId = coreBounds.offsetId
                addOffset = coreBounds.addOffset
                maxId = coreBounds.maxId
                minId = coreBounds.minId
            }
            request = source.request(Api.functions.messages.getSavedHistory(flags: getSavedHistoryFlags, parentPeer: parentPeer, peer: inputSubPeer, offsetId: offsetId, offsetDate: 0, addOffset: addOffset, limit: Int32(selectedLimit), maxId: maxId, minId: minId, hash: hash))
        } else {
            var offsetId: Int32
            var addOffset: Int32
            let selectedLimit = count
            var maxId: Int32
            var minId: Int32
            
            switch direction {
            case let .range(start, end):
                if start.id <= end.id {
                    offsetId = start.id <= 1 ? 1 : (start.id - 1)
                    addOffset = Int32(-selectedLimit)
                    // max_id is exclusive and the range closed below includes its end: a hole of one id
                    // (`1 ... 1` under a top message of 2, which the account reset leaves) asked with max_id
                    // 1 got nothing and was closed without its message.
                    maxId = end.id == Int32.max ? end.id : (end.id + 1)
                    minId = start.id - 1
                    
                    let rangeStartId = start.id
                    let rangeEndId = min(end.id, Int32.max - 1)
                    if rangeStartId <= rangeEndId {
                        minMaxRange = rangeStartId ... rangeEndId
                    } else {
                        minMaxRange = rangeStartId ... rangeStartId
                        assertionFailure()
                    }
                } else {
                    offsetId = start.id == Int32.max ? start.id : (start.id + 1)
                    addOffset = 0
                    maxId = start.id == Int32.max ? start.id : (start.id + 1)
                    // min_id is exclusive, so a downward range's own end is not asked for, though an empty
                    // answer closes it with the rest (`minMaxRange`). No caller loses a message to that: views
                    // ask down to 1, which min_id 0 includes (`MessageHistoryViewState`), and SparseMessageList
                    // passes the id below the range it wants as `end`. The upward arm adds one to its end
                    // instead (above); changing this one means changing SparseMessageList with it.
                    minId = end.id == 1 ? 0 : end.id
                    
                    let rangeStartId = end.id
                    let rangeEndId = min(start.id, Int32.max - 1)
                    if rangeStartId <= rangeEndId {
                        minMaxRange = rangeStartId ... rangeEndId
                    } else {
                        minMaxRange = rangeStartId ... rangeStartId
                        assertionFailure()
                    }
                }
            case let .aroundId(id):
                offsetId = id.id
                addOffset = Int32(-selectedLimit / 2)
                maxId = Int32.max
                // min_id is exclusive and the fill closes over its anchor: min_id 1 left message 1 out of a
                // fill anchored at it, which was then never loaded. 0 is no bound.
                minId = 0
                minMaxRange = 1 ... Int32.max - 1
            }

            if let coreBounds {
                offsetId = coreBounds.offsetId
                addOffset = coreBounds.addOffset
                maxId = coreBounds.maxId
                minId = coreBounds.minId
            }
            request = source.request(Api.functions.messages.getHistory(peer: inputPeer, offsetId: offsetId, offsetDate: 0, addOffset: addOffset, limit: Int32(selectedLimit), maxId: maxId, minId: minId, hash: 0))
        }
    case let .tag(tag):
        assert(tag.containsSingleElement)
        if tag == .liveLocation {
            let selectedLimit = count
            
            switch direction {
            case .aroundId, .range:
                implicitelyFillHole = true
            }
            minMaxRange = 1 ... (Int32.max - 1)
            request = source.request(Api.functions.messages.getRecentLocations(peer: inputPeer, limit: Int32(selectedLimit), hash: 0))
        } else if let filter = messageFilterForTagMask(tag) {
            var offsetId: Int32
            var addOffset: Int32
            let selectedLimit = count
            var maxId: Int32
            var minId: Int32
            
            switch direction {
            case let .range(start, end):
                if start.id <= end.id {
                    offsetId = start.id <= 1 ? 1 : (start.id - 1)
                    addOffset = Int32(-selectedLimit)
                    maxId = end.id
                    minId = start.id - 1
                    
                    let rangeStartId = start.id
                    let rangeEndId = min(end.id, Int32.max - 1)
                    if rangeStartId <= rangeEndId {
                        minMaxRange = rangeStartId ... rangeEndId
                    } else {
                        minMaxRange = rangeStartId ... rangeStartId
                        assertionFailure()
                    }
                } else {
                    offsetId = start.id == Int32.max ? start.id : (start.id + 1)
                    addOffset = 0
                    maxId = start.id == Int32.max ? start.id : (start.id + 1)
                    minId = end.id
                    
                    let rangeStartId = end.id
                    let rangeEndId = min(start.id, Int32.max - 1)
                    if rangeStartId <= rangeEndId {
                        minMaxRange = rangeStartId ... rangeEndId
                    } else {
                        minMaxRange = rangeStartId ... rangeStartId
                        assertionFailure()
                    }
                }
            case let .aroundId(id):
                offsetId = id.id
                addOffset = Int32(-selectedLimit / 2)
                maxId = Int32.max
                minId = 1
                
                minMaxRange = 1 ... (Int32.max - 1)
            }
            
            var flags: Int32 = 0
            var topMsgId: Int32?
            if let threadId = peerInput.requestThreadId(accountPeerId: accountPeerId, peer: peer) {
                flags |= (1 << 1)
                topMsgId = Int32(clamping: threadId)
            }
            
            var savedPeerId: Api.InputPeer?
            if let subPeerId = peerInput.requestSubPeerId(accountPeerId: accountPeerId, peer: peer), let subPeer = subPeer, subPeer.id == subPeerId {
                if let inputPeer = apiInputPeer(subPeer) {
                    flags |= 1 << 2
                    savedPeerId = inputPeer
                }
            }
            
            if let coreBounds {
                offsetId = coreBounds.offsetId
                addOffset = coreBounds.addOffset
                maxId = coreBounds.maxId
                minId = coreBounds.minId
            }
            request = source.request(Api.functions.messages.search(flags: flags, peer: inputPeer, q: "", fromId: nil, savedPeerId: savedPeerId, savedReaction: nil, topMsgId: topMsgId, filter: filter, minDate: 0, maxDate: 0, offsetId: offsetId, addOffset: addOffset, limit: Int32(selectedLimit), maxId: maxId, minId: minId, hash: 0))
        } else {
            assertionFailure()
            minMaxRange = 1 ... 1
            request = .never()
        }
    case let .customTag(customTag, regularTag):
        if let reaction = ReactionsMessageAttribute.reactionFromMessageTag(tag: customTag) {
            var offsetId: Int32
            var addOffset: Int32
            let selectedLimit = count
            var maxId: Int32
            var minId: Int32
            
            switch direction {
            case let .range(start, end):
                if start.id <= end.id {
                    offsetId = start.id <= 1 ? 1 : (start.id - 1)
                    addOffset = Int32(-selectedLimit)
                    maxId = end.id
                    minId = start.id - 1
                    
                    let rangeStartId = start.id
                    let rangeEndId = min(end.id, Int32.max - 1)
                    if rangeStartId <= rangeEndId {
                        minMaxRange = rangeStartId ... rangeEndId
                    } else {
                        minMaxRange = rangeStartId ... rangeStartId
                        assertionFailure()
                    }
                } else {
                    offsetId = start.id == Int32.max ? start.id : (start.id + 1)
                    addOffset = 0
                    maxId = start.id == Int32.max ? start.id : (start.id + 1)
                    minId = end.id
                    
                    let rangeStartId = end.id
                    let rangeEndId = min(start.id, Int32.max - 1)
                    if rangeStartId <= rangeEndId {
                        minMaxRange = rangeStartId ... rangeEndId
                    } else {
                        minMaxRange = rangeStartId ... rangeStartId
                        assertionFailure()
                    }
                }
            case let .aroundId(id):
                offsetId = id.id
                addOffset = Int32(-selectedLimit / 2)
                maxId = Int32.max
                minId = 1
                
                minMaxRange = 1 ... (Int32.max - 1)
            }
            
            var flags: Int32 = 0
            var topMsgId: Int32?
            if let threadId = peerInput.requestThreadId(accountPeerId: accountPeerId, peer: peer) {
                flags |= (1 << 1)
                topMsgId = Int32(clamping: threadId)
            }
            
            var savedPeerId: Api.InputPeer?
            if let subPeerId = peerInput.requestSubPeerId(accountPeerId: accountPeerId, peer: peer), let subPeer = subPeer, subPeer.id == subPeerId {
                if let inputPeer = apiInputPeer(subPeer) {
                    flags |= 1 << 2
                    savedPeerId = inputPeer
                }
            }
            
            var mappedFilter: Api.MessagesFilter = .inputMessagesFilterEmpty
            if let regularTag {
                if let filter = messageFilterForTagMask(regularTag) {
                    mappedFilter = filter
                } else {
                    Logger.shared.log("fetchMessageHistoryHole", "fetch for \(peerInput) direction \(direction) space \(space): unknown filter for tag \(regularTag.rawValue)")
                    assertionFailure()
                    return nil
                }
            }
            
            flags |= 1 << 3
            
            if let coreBounds {
                offsetId = coreBounds.offsetId
                addOffset = coreBounds.addOffset
                maxId = coreBounds.maxId
                minId = coreBounds.minId
            }
            request = source.request(Api.functions.messages.search(flags: flags, peer: inputPeer, q: "", fromId: nil, savedPeerId: savedPeerId, savedReaction: [reaction.apiReaction], topMsgId: topMsgId, filter: mappedFilter, minDate: 0, maxDate: 0, offsetId: offsetId, addOffset: addOffset, limit: Int32(selectedLimit), maxId: maxId, minId: minId, hash: 0))
        } else {
            assertionFailure()
            minMaxRange = 1 ... 1
            return nil
        }
    }
    if peer is TelegramCommunity {
        // A community has no history of its own (its dialog, `dialogCommunity`, has no top message; its linked peers
        // carry theirs) and the server answers any history request for one with 400 COMMUNITY_ID_INVALID: the fill is
        // answered here, empty, so its hole closes as an empty history's does instead of being asked again.
        return HistoryFillRequestBuild(request: .single(.messages(.init(messages: [], topics: [], chats: [], users: []))), implicitelyFillHole: implicitelyFillHole, minMaxRange: minMaxRange)
    }
    return HistoryFillRequestBuild(request: request, implicitelyFillHole: implicitelyFillHole, minMaxRange: minMaxRange)
}

/// A fill of the old path: asked again, from its request, for as long as another process moves the chat's feed while its
/// answer is on its way (`ForeignFeedMark`).
/// `pendingReferences`: where a fill that stores before resolving registers the reply targets and stories it is
/// fetching, so the views it feeds draw them as skeletons. Fills nobody is looking at pass nil.
func fetchMessageHistoryHole(accountPeerId: PeerId, source: FetchMessageHistoryHoleSource, postbox: Postbox, peerInput: FetchMessageHistoryHoleThreadInput, namespace: MessageId.Namespace, direction: MessageHistoryViewRelativeHoleDirection, space: MessageHistoryHoleOperationSpace, count rawCount: Int, pendingReferences: PendingMessageReferences? = nil) -> Signal<FetchMessageHistoryHoleResult?, NoError> {
    return askingAgainWhenAnotherProcessMovesTheFeed(describe: {
        return "fetchMessageHistoryHole: fetch for \(peerInput) space \(space)"
    }, { moved in
        return fetchMessageHistoryHoleAttempt(accountPeerId: accountPeerId, source: source, postbox: postbox, peerInput: peerInput, namespace: namespace, direction: direction, space: space, count: rawCount, pendingReferences: pendingReferences, movedByAnotherProcess: moved)
    })
}

/// One attempt of `fetchMessageHistoryHole`. `movedByAnotherProcess` is called when it stored nothing because another
/// process moved the chat's feed since the request went out; it then reports nil.
private func fetchMessageHistoryHoleAttempt(accountPeerId: PeerId, source: FetchMessageHistoryHoleSource, postbox: Postbox, peerInput: FetchMessageHistoryHoleThreadInput, namespace: MessageId.Namespace, direction: MessageHistoryViewRelativeHoleDirection, space: MessageHistoryHoleOperationSpace, count rawCount: Int, pendingReferences: PendingMessageReferences?, movedByAnotherProcess: @escaping () -> Void) -> Signal<FetchMessageHistoryHoleResult?, NoError> {
    let count = min(100, rawCount)
    let feedPeerId: PeerId?
    switch peerInput {
    case let .direct(peerId, _):
        feedPeerId = peerId
    case .threadFromChannel:
        feedPeerId = nil
    }
    
    return postbox.stateView()
    |> mapToSignal { view -> Signal<AuthorizedAccountState, NoError> in
        if let state = view.state as? AuthorizedAccountState {
            return .single(state)
        } else {
            return .complete()
        }
    }
    |> take(1)
    |> mapToSignal { _ -> Signal<FetchMessageHistoryHoleResult?, NoError> in
        // The newest id the space proves before the request goes out (`historyFillHolesKeptBelowNewerStore`): read before
        // any attempt is sent, so a message stored (or an anchor raised) after it counts as in flight.
        return postbox.transaction { transaction -> (Peer?, Int64, Peer?, MessageId.Id?, ForeignFeedMark) in
            let feedMark = ForeignFeedMark(transaction: transaction, peerId: feedPeerId)
            switch peerInput {
            case let .direct(peerId, threadId):
                let peer = transaction.getPeer(peerId)
                var subPeerId: PeerId?
                if let peer {
                    subPeerId = peerInput.requestSubPeerId(accountPeerId: accountPeerId, peer: peer)
                }
                let newestAtSend = historyFillSpaceProvenTop(transaction: transaction, peerId: peerId, threadId: threadId, namespace: namespace, space: space)
                return (peer, 0, subPeerId.flatMap(transaction.getPeer), newestAtSend, feedMark)
            case let .threadFromChannel(channelMessageId):
                return (transaction.getPeer(channelMessageId.peerId), 0, nil, nil, feedMark)
            }
        }
        |> mapToSignal { (peer, hash, subPeer, newestAtSend, feedMark) -> Signal<FetchMessageHistoryHoleResult?, NoError> in
            guard let peer = peer else {
                return .single(FetchMessageHistoryHoleResult(removedIndices: IndexSet(), strictRemovedIndices: IndexSet(), actualPeerId: nil, actualThreadId: nil, ids: []))
            }
            guard let inputPeer = forceApiInputPeer(peer) else {
                return .single(FetchMessageHistoryHoleResult(removedIndices: IndexSet(), strictRemovedIndices: IndexSet(), actualPeerId: nil, actualThreadId: nil, ids: []))
            }
            
            print("fetchMessageHistoryHole for \(peerInput) direction \(direction) space \(space)")
            Logger.shared.log("fetchMessageHistoryHole", "fetch for \(peerInput) direction \(direction) space \(space)")
            guard let build = historyFillRequest(accountPeerId: accountPeerId, source: source, peer: peer, inputPeer: inputPeer, subPeer: subPeer, hash: hash, peerInput: peerInput, direction: direction, space: space, count: count, coreBounds: nil) else {
                return .never()
            }
            let request = build.request
            let implicitelyFillHole = build.implicitelyFillHole
            let minMaxRange = build.minMaxRange
            
            // When the attempt that was answered went out, on the record's clock: an edit the replay received since
            // then can postdate the answer, which then stores the edit in place of its message
            // (`fetchedMessagesWithRecentEdits`). Every retry sends the request again, and resets it.
            let requestSentAt = Atomic<Double>(value: FetchedAnswerAge.now())
            let timedRequest: Signal<Api.messages.Messages, MTRpcError> = deferred {
                let _ = requestSentAt.swap(FetchedAnswerAge.now())
                return request
            }
            // A transient error (a 5xx, a flood wait the engine handed back) is retried until the request
            // succeeds, with a growing delay, and never given up; a definite answer (a 4xx, CHANNEL_PRIVATE)
            // closes nothing and is logged (HistoryFillRequestRetry.swift, owner decision D4, audit Q15).
            return historyFillRequestRetryingTransientErrors(timedRequest, describe: {
                return "fetch for \(peerInput) direction \(direction) space \(space)"
            })
            |> mapToSignal { result -> Signal<FetchMessageHistoryHoleResult?, NoError> in
                guard let result = result else {
                    return .single(nil)
                }
                // When the answer arrived, on the record's clock: an answer that has grown older than the record
                // of recent deletions keeps one by the time it would be stored is not stored (FetchedAnswerAge).
                let answeredAt = FetchedAnswerAge.now()
                let sentAt = requestSentAt.with { $0 }
                return postbox.transaction { transaction -> Signal<FetchMessageHistoryHoleResult?, NoError> in
                    let answer = parseHistoryFillAnswer(transaction: transaction, postbox: postbox, result: result, accountPeerId: accountPeerId, peer: peer, peerInput: peerInput, namespace: namespace, space: space)
                    let storeMessages = answer.storeMessages
                    let parsedPeers = answer.parsedPeers
                    // What the answer fills is decided from the answer alone (none of this reads the
                    // transaction), so the stored messages it covers can be read before anything is written.
                    let (filledRange, strictFilledIndices) = historyFillFilledRange(answer: answer, accountPeerId: accountPeerId, peer: peer, peerInput: peerInput, namespace: namespace, direction: direction, space: space, count: count, minMaxRange: minMaxRange, implicitelyFillHole: implicitelyFillHole)
                    
                    // Stored messages of a private chat or a basic group (or of a thread of one) that the answer
                    // leaves out of `filledRange` are confirmed before anything is written (HistoryFillReconciliation.swift).
                    // Nil for every other fill and for a fill that left nothing out: those proceed as before.
                    let reconciliation = historyFillReconciliation(transaction: transaction, peer: peer, peerInput: peerInput, namespace: namespace, space: space, direction: direction, filledRange: filledRange, storeMessages: storeMessages)
                    let closedRange = reconciliation?.plan.closedRange ?? filledRange
                    let closedStrictFilledIndices: IndexSet
                    if closedRange == filledRange {
                        closedStrictFilledIndices = strictFilledIndices
                    } else {
                        closedStrictFilledIndices = strictFilledIndices.intersection(IndexSet(integersIn: Int(closedRange.lowerBound) ... Int(closedRange.upperBound)))
                    }
                    
                    let store = historyFillStore(transaction: transaction, postbox: postbox, source: source, accountPeerId: accountPeerId, peer: peer, peerInput: peerInput, namespace: namespace, space: space, answer: answer, filledRange: filledRange, closedRange: closedRange, closedStrictFilledIndices: closedStrictFilledIndices, reconciliation: reconciliation, sentAt: sentAt, answeredAt: answeredAt, newestAtSend: newestAtSend, pendingReferences: pendingReferences, movedByAnotherProcess: { transaction in
                        if feedMark.moved(transaction: transaction, peerId: feedPeerId) {
                            movedByAnotherProcess()
                            return true
                        }
                        return false
                    }, oldPath: true)
                    
                    guard let confirming = reconciliation else {
                        return store(nil)
                    }
                    Logger.shared.log("fetchMessageHistoryHole", "fetch for \(peerInput) space \(space): confirming \(confirming.plan.batch.count) stored message(s) left out, closing \(confirming.plan.closedRange) of \(filledRange)")
                    // Nothing is stored and no hole closes until the confirmation answers (it retries every
                    // error); a fill disposed meanwhile (its view went away) writes nothing. It goes through
                    // the fill's own source, so a preload fill (ChatHistoryPreloadManager, `.download`)
                    // confirms through its download session.
                    return confirmStoredMessages(accountPeerId: accountPeerId, postbox: postbox, source: source, ids: confirming.plan.batch, knownPeers: parsedPeers)
                    |> take(1)
                    |> mapToSignal { confirmation -> Signal<FetchMessageHistoryHoleResult?, NoError> in
                        return store(confirmation)
                    }
                }
                |> switchToLatest
            }
        }
    }
}

func groupBoundaryPeer(_ peerId: PeerId, accountPeerId: PeerId) -> Api.Peer {
    switch peerId.namespace {
        case Namespaces.Peer.CloudUser:
            return Api.Peer.peerUser(.init(userId: peerId.id._internalGetInt64Value()))
        case Namespaces.Peer.CloudGroup:
            return Api.Peer.peerChat(.init(chatId: peerId.id._internalGetInt64Value()))
        case Namespaces.Peer.CloudChannel:
            return Api.Peer.peerChannel(.init(channelId: peerId.id._internalGetInt64Value()))
        default:
            return Api.Peer.peerUser(.init(userId: accountPeerId.id._internalGetInt64Value()))
    }
}

/// Fills `hole` of `groupId`'s chat list from one fetched page. Answers older than the record of recent deletions
/// keeps one (`FetchedAnswerAge`) write nothing, and the fill starts again after `FetchedAnswerAge.staleRestartDelay`
/// for its place in the row (`staleRestarts`, which callers leave at 0). It never gives up.
///
/// Stored messages above a dialog's top message are left as they are (spec section 3 point 3, as amended
/// 2026-10-24): the fill moves no pts while updates keep being applied around it, so a message that arrived while
/// the page was in flight would never be delivered again if the fill deleted it. Only the account reset deletes a
/// ghost tail.
func fetchChatListHole(postbox: Postbox, network: Network, accountPeerId: PeerId, groupId: PeerGroupId, hole: ChatListHole, staleRestarts: Int = 0) -> Signal<Never, NoError> {
    let location: FetchChatListLocation
    switch groupId {
        case .root:
            location = .general
        case .group:
            location = .group(groupId)
    }
    // The folder changes noted before the page's request goes out (`chatListFolderChangeMark`): a chat whose folder
    // changes later gets no folder from the page. Likewise the pinned lists' server writes (`pinnedItemsServerWriteMark`;
    // owner, 2026-11-05: "Epoch guard, both (Recommended)").
    return postbox.transaction { transaction -> (folder: Int64, pinned: Int64, counters: Int64) in
        return (transaction.chatListFolderChangeMark(), transaction.pinnedItemsServerWriteMark(), transaction.messageCounterChangeMark())
    }
    |> mapToSignal { marks -> Signal<(fetchedChats: FetchedChatList?, fetchStartedAt: Double, folderChangeMark: Int64, pinnedWriteMark: Int64, counterMark: Int64), NoError> in
        let fetchStartedAt = FetchedAnswerAge.now()
        return fetchChatList(accountPeerId: accountPeerId, postbox: postbox, network: network, location: location, upperBound: hole.index, hash: 0, limit: chatListPageLimit(location: location, upperBound: hole.index))
        |> map { fetchedChats -> (fetchedChats: FetchedChatList?, fetchStartedAt: Double, folderChangeMark: Int64, pinnedWriteMark: Int64, counterMark: Int64) in
            return (fetchedChats: fetchedChats, fetchStartedAt: fetchStartedAt, folderChangeMark: marks.folder, pinnedWriteMark: marks.pinned, counterMark: marks.counters)
        }
    }
    |> mapToSignal { answer -> Signal<Never, NoError> in
        // When the page's first request was sent (`FetchedAnswerAge.now()`): no answer the fill writes is older.
        let fetchStartedAt = answer.fetchStartedAt
        guard let fetchedChats = answer.fetchedChats else {
            return postbox.transaction { transaction -> Void in
                transaction.replaceChatListHole(groupId: groupId, index: hole.index, hole: nil)
            }
            |> ignoreValues
        }
        return withResolvedAssociatedMessages(postbox: postbox, source: .network(network), accountPeerId: accountPeerId, parsedPeers: fetchedChats.peers, storeMessages: fetchedChats.storeMessages + fetchedChats.topicTopMessages, resolveThreads: false, { transaction, additionalPeers, additionalMessages -> Bool in
            // Answers older than the record of recent deletions keeps one may predate a deletion it has already
            // forgotten (FetchedAnswerAge): they write nothing, the hole stays, and the fill starts again below.
            if FetchedAnswerAge.isTooOldToStore(answeredAt: fetchStartedAt) {
                Logger.shared.log("State", "chat list hole fill: the answers are \(Int(FetchedAnswerAge.now() - fetchStartedAt)) s old, older than the record of recent deletions keeps one; writing nothing, fetching the page again")
                return false
            }
            writeFetchedChatListPage(transaction: transaction, accountPeerId: accountPeerId, groupId: groupId, hole: hole, fetchedChats: fetchedChats, additionalPeers: additionalPeers, additionalMessages: additionalMessages, fetchStartedAt: fetchStartedAt, folderChangeMark: answer.folderChangeMark, pinnedWriteMark: answer.pinnedWriteMark, writesChannelStates: true, counterMark: answer.counterMark)
            return true
        })
        |> mapToSignal { written -> Signal<Never, NoError> in
            if written {
                return .complete()
            }
            let restarts = staleRestarts + 1
            let restartDelay = FetchedAnswerAge.staleRestartDelay(restarts)
            Logger.shared.log("State", "chat list hole fill: restart \(restarts) in a row after answers too old to store, waiting \(restartDelay) s first")
            let restart = fetchChatListHole(postbox: postbox, network: network, accountPeerId: accountPeerId, groupId: groupId, hole: hole, staleRestarts: restarts)
            if restartDelay > 0.0 {
                // Inside this fill's subscription, so whoever holds it (the chat-list hole manager) still cancels the
                // wait.
                return restart |> delay(restartDelay, queue: Queue.concurrentDefaultQueue())
            }
            return restart
        }
    }
}

/// A chat-list page's write (`fetchChatListHole`'s, one transaction): peers, drafts, thread infos, the top messages
/// and reply targets through the recent-deletion and recent-edit filters, a hole above a private chat's or basic group's
/// top (invariant 14), read states, cached data, the hole replaced by the next one, inclusions, channel states (when
/// `writesChannelStates`: the old path; on the core path a page's channel pts are the channel machine's, M4), the pinned
/// order on a top page, summaries.
/// The chats a queued grouped-peers (archive) entry moves (`OperationLogTags.SynchronizeGroupedPeers`, one global log).
private func queuedGroupedPeersPeerIds(transaction: Transaction) -> Set<PeerId> {
    var result = Set<PeerId>()
    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeGroupedPeers, { entry in
        if let operation = entry.contents as? SynchronizeGroupedPeersOperation {
            result.insert(operation.peerId)
        }
        return true
    })
    return result
}

/// `counterMark`: the counter changes noted before the page's request went out (a key changed since takes nothing).
func writeFetchedChatListPage(transaction: Transaction, accountPeerId: PeerId, groupId: PeerGroupId, hole: ChatListHole, fetchedChats: FetchedChatList, additionalPeers: AccumulatedPeers, additionalMessages: [StoreMessage], fetchStartedAt: Double, folderChangeMark: Int64, pinnedWriteMark: Int64?, writesChannelStates: Bool, counterMark: Int64? = nil) {
    updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: fetchedChats.peers.union(with: additionalPeers))
    _internal_applyFetchedChatInputStates(transaction: transaction, accountPeerId: accountPeerId, inputStates: fetchedChats.inputStates)
    for (thread, draft) in fetchedChats.threadInputStates {
        _internal_applyFetchedDialogDraft(transaction: transaction, accountPeerId: accountPeerId, peerId: thread.peerId, threadId: thread.threadId, draft: draft)
    }

    for (threadMessageId, data) in fetchedChats.threadInfos {
        // A local read ahead of the server's is kept (M6's forum-topic read fixes).
        if let entry = StoredMessageHistoryThreadInfo(messageHistoryThreadDataKeepingLocalRead(stored: storedMessageHistoryThreadData(transaction: transaction, peerId: threadMessageId.peerId, threadId: threadMessageId.threadId), server: data.data)) {
            transaction.setMessageHistoryThreadInfo(peerId: threadMessageId.peerId, threadId: threadMessageId.threadId, info: entry)
        }
        // Ahead of the store by the page's pts for the channel (a topic resolved by a later request is at least as new).
        writeServerMessageCounters(transaction: transaction, peerId: threadMessageId.peerId, threadId: threadMessageId.threadId, topMessageId: data.topMessageId, counters: ServerMessageCounters(mentions: data.unreadMentionCount, reactions: data.unreadReactionCount, pollVotes: data.unreadPollVoteCount), kind: .page, pageMark: counterMark, aheadPts: messageCounterAheadPts(transaction: transaction, peerId: threadMessageId.peerId, answerPts: fetchedChats.channelStates[threadMessageId.peerId]))
    }
    
    transaction.updateCurrentPeerNotificationSettings(fetchedChats.notificationSettings)
    // A top message or reply target deleted while the answers were in flight is not stored again (owner
    // decision D2): its chat's holes stay as they are, from that top message up, so the chat's next history
    // fill asks the server what is there now, and its chat-list entry keeps the newest message still
    // stored, as after a deletion that lands once the top message is stored. One edited while the answers
    // were in flight is stored as its edit (owner decision 2026-10-25).
    let topMessages = fetchedMessagesWithRecentEdits(transaction: transaction, messages: fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: fetchedChats.storeMessages, logTag: "State", logPrefix: "chat list hole fill, top messages"), since: fetchStartedAt, logTag: "State", logPrefix: "chat list hole fill, top messages")
    // Under the proved writes each chat's dialog top is the proved write's (`writeDialogTop`), its view read before the
    // tops are stored: the hole above a confirming chat's stored ids, the first anchor, a new channel state's anchor.
    var provedTops: [ProvedDialogTop]?
    if ProvedHistoryWrites.current == .lean {
        var newStates = Set<PeerId>()
        for (peerId, _) in fetchedChats.channelStates where writesChannelStates && fetchedChats.topMessageIds[peerId] != nil && !(transaction.getPeerChatState(peerId) is ChannelState) {
            newStates.insert(peerId)
        }
        provedTops = provedDialogTopsRead(transaction: transaction, tops: fetchedChatTopMessageIds(fetchedChats), newStates: newStates)
    }
    let _ = transaction.addMessages(topMessages, location: .UpperHistoryBlock)
    // A forum's topic tops are not its top: stored apart, under R2's hole, they clear none (R3).
    let topicTopMessages = fetchedMessagesWithRecentEdits(transaction: transaction, messages: fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: fetchedChats.topicTopMessages, logTag: "State", logPrefix: "chat list hole fill, topic tops"), since: fetchStartedAt, logTag: "State", logPrefix: "chat list hole fill, topic tops")
    let _ = transaction.addMessages(topicTopMessages, location: .Random)
    refreshStoredForumTopics(transaction: transaction, topics: fetchedChats.forumTopics, messages: topMessages + topicTopMessages)
    let _ = transaction.addMessages(fetchedMessagesWithRecentEdits(transaction: transaction, messages: fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: additionalMessages, logTag: "State", logPrefix: "chat list hole fill, reply targets"), since: fetchStartedAt, logTag: "State", logPrefix: "chat list hole fill, reply targets"), location: .Random)
    // The stored messages above a private chat's or basic group's top stay (this fill moves no pts, so one may
    // have arrived while the page was in flight; owner, 2026-10-24), but under a hole from the lowest of them up
    // (the top's `.UpperHistoryBlock` store clears none while they are stored above it): the chat's next history
    // fill asks the server about them and deletes only those it no longer has (owner, 2026-10-25). After an
    // account reset, a chat beyond its first page is where a message deleted during the gap waits. A channel's
    // revalidation covers its own.
    if let provedTops {
        provedDialogTopsApply(transaction: transaction, tops: provedTops)
    } else {
    var lowestAboveTop: [PeerId: MessageId.Id] = [:]
    for id in storedCloudMessagesAboveTopMessages(transaction: transaction, fetchedChats: fetchedChats) where id.peerId.namespace == Namespaces.Peer.CloudUser || id.peerId.namespace == Namespaces.Peer.CloudGroup {
        lowestAboveTop[id.peerId] = min(lowestAboveTop[id.peerId] ?? id.id, id.id)
    }
    for (peerId, lowestId) in lowestAboveTop where lowestId < Int32.max - 1 {
        transaction.addHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: lowestId ... (Int32.max - 1))
    }
    if !lowestAboveTop.isEmpty {
        Logger.shared.log("State", "chat list hole fill: stored messages above the top of \(lowestAboveTop.keys.sorted()) left under a hole for their next history fill")
    }
    // A private chat or basic group without an anchor takes its dialog's top (R1).
    setFirstHistoryAnchorsFromDialogTops(transaction: transaction, tops: fetchedChats.topMessageIds.compactMapValues { $0.namespace == Namespaces.Message.Cloud ? $0.id : nil })
    }
    // A local read the server has not got yet is kept, and pushed (R-3).
    resetIncomingReadStatesKeepingLocalMarks(transaction: transaction, fetchedChats.readStates, context: "chat list hole fill")
    
    for (peerId, autoremoveValue) in fetchedChats.ttlPeriods {
        transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, current in
            if peerId.namespace == Namespaces.Peer.CloudUser {
                let current = (current as? CachedUserData) ?? CachedUserData()
                return current.withUpdatedAutoremoveTimeout(autoremoveValue)
            } else if peerId.namespace == Namespaces.Peer.CloudChannel {
                let current = (current as? CachedChannelData) ?? CachedChannelData()
                return current.withUpdatedAutoremoveTimeout(autoremoveValue)
            } else if peerId.namespace == Namespaces.Peer.CloudGroup {
                let current = (current as? CachedGroupData) ?? CachedGroupData()
                return current.withUpdatedAutoremoveTimeout(autoremoveValue)
            } else {
                return current
            }
        })
    }
    for (peerId, value) in fetchedChats.viewForumAsMessages {
        if value {
            transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, current in
                if peerId.namespace == Namespaces.Peer.CloudChannel {
                    let current = (current as? CachedChannelData) ?? CachedChannelData()
                    return current.withUpdatedViewForumAsMessages(.known(value))
                } else {
                    return current
                }
            })
        }
    }
    applyFetchedDialogSpamMarks(transaction: transaction, spamMarks: fetchedChats.spamMarks)
    
    transaction.replaceChatListHole(groupId: groupId, index: hole.index, hole: fetchedChats.lowerNonPinnedIndex.flatMap(ChatListHole.init))
    if fetchedChats.archiveWasLeftOut {
        transaction.addChatListHole(groupId: Namespaces.PeerGroup.archive, hole: topChatListHole)
        noteArchivePage(transaction: transaction, leftOut: true)
    } else if groupId == Namespaces.PeerGroup.archive || fetchedChats.peerGroupIds.values.contains(Namespaces.PeerGroup.archive) {
        noteArchivePage(transaction: transaction, leftOut: false)
    }
    
    // A chat keeps its stored folder when its folder move is still queued (a grouped-peers entry: the page may predate
    // the move's reaching the server; the owner's ruling on M6b's P4, "Keep local folder", as the pinned chats keep a
    // queued local change), or when its folder changed after the page's request went out, by a local move or by the
    // server's folder update (`folderChangeMark`; the owner's ruling on seed 165, "Skip folders changed since request":
    // a move answered and its entry removed before a page requested earlier was written). Its messages are stored as
    // for any chat.
    let queuedFolderMoves = queuedGroupedPeersPeerIds(transaction: transaction)
    let pagePeerIds = Set(fetchedChats.chatPeerIds).union(fetchedChats.peerGroupIds.keys)
    let keptFolders = pagePeerIds.filter { peerId in
        return queuedFolderMoves.contains(peerId) || transaction.chatListFolderChanged(peerId, since: folderChangeMark)
    }
    if !keptFolders.isEmpty {
        Logger.shared.log("State", "chat list page of \(groupId): keeping the stored folder of \(keptFolders.map { "\($0)" }.sorted()), their folder moves are queued or changed since the request")
    }
    
    for peerId in fetchedChats.chatPeerIds where !keptFolders.contains(peerId) {
        if let peer = transaction.getPeer(peerId) {
            transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: groupId, pinningIndex: transaction.getPeerChatListIndex(peerId)?.1.pinningIndex, minTimestamp: minTimestampForPeerInclusion(peer)))
        } else {
            assertionFailure()
        }
    }
    
    for (peerId, peerGroupId) in fetchedChats.peerGroupIds where !keptFolders.contains(peerId) {
        if let peer = transaction.getPeer(peerId) {
            transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: peerGroupId, pinningIndex: nil, minTimestamp: minTimestampForPeerInclusion(peer)))
        } else {
            assertionFailure()
        }
    }
    
    for (peerId, pts) in fetchedChats.channelStates where writesChannelStates {
        if let current = transaction.getPeerChatState(peerId) as? ChannelState {
            // A page that moves a channel's pts forward also raises its invalidatedPts, so the messages stored
            // before it are revalidated (HistoryViewStateValidation), as after channelDifferenceTooLong.
            // It never lowers it: an older page's lower pts would stop the revalidation of what the higher
            // one marks. A page below the stored pts is older than what the channel delivered: its pts, invalidatedPts
            // and anchor stay (the no-hidden-gap design's R4 never lowers a pts). A channel whose pts did not move is
            // left alone.
            if pts > current.pts {
                transaction.setPeerChatState(peerId, state: current.withUpdatedPts(pts).withUpdatedInvalidatedPts(max(current.invalidatedPts ?? pts, pts)))
                // A pts jump is a reset (R4): what the channel delivered in between is holed in every space below the
                // dialog's top, which is the anchor; in-order delivery from the new pts would clear R2's hole, made in
                // the top's own spaces only, otherwise.
                setHistoryAnchorForPtsJump(transaction: transaction, peerId: peerId, topMessageId: fetchedChats.topMessageIds[peerId]?.id)
            }
        } else {
            // The dialog's top is the channel's anchor: every message above it is newer than the dialog's pts (F-1), its
            // history below unknown (R1).
            if let top = fetchedChats.topMessageIds[peerId]?.id {
                if provedTops != nil {
                    // The proved write moved the anchor already; the state mirrors it.
                    setNewChannelStateMirroringAnchor(transaction: transaction, peerId: peerId, pts: pts)
                } else {
                    setNewChannelStateFromDialogTop(transaction: transaction, peerId: peerId, pts: pts, topMessageId: top)
                }
            } else {
                transaction.setPeerChatState(peerId, state: ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: .none)
            }
        }
    }
    
    if let replacePinnedItemIds = fetchedChats.pinnedItemIds {
        // A queued local pinned change is kept, its base moved to this list (M6b, "keep local, re-base").
        setServerPinnedItemIds(transaction: transaction, groupId: groupId, server: replacePinnedItemIds.map(PinnedItemId.peer), since: pinnedWriteMark)
    }
    
    // A channel's dialog above its stored pts (the core path leaves the pts to the channel machine) counts updates still on
    // their way: its keys are noted (confirmed means exact, D5).
    for (peerId, summary) in fetchedChats.mentionTagSummaries {
        writeServerMessageCounter(transaction: transaction, peerId: peerId, threadId: nil, counterKind: .mention, topMessageId: summary.range.maxId, count: summary.count, kind: .page, pageMark: counterMark, aheadPts: messageCounterAheadPts(transaction: transaction, peerId: peerId, answerPts: fetchedChats.channelStates[peerId]))
    }
    for (peerId, summary) in fetchedChats.reactionTagSummaries {
        writeServerMessageCounter(transaction: transaction, peerId: peerId, threadId: nil, counterKind: .reaction, topMessageId: summary.range.maxId, count: summary.count, kind: .page, pageMark: counterMark, aheadPts: messageCounterAheadPts(transaction: transaction, peerId: peerId, answerPts: fetchedChats.channelStates[peerId]))
    }
    for (peerId, summary) in fetchedChats.pollVoteTagSummaries {
        writeServerMessageCounter(transaction: transaction, peerId: peerId, threadId: nil, counterKind: .pollVote, topMessageId: summary.range.maxId, count: summary.count, kind: .page, pageMark: counterMark, aheadPts: messageCounterAheadPts(transaction: transaction, peerId: peerId, answerPts: fetchedChats.channelStates[peerId]))
    }
    
    for (groupId, summary) in fetchedChats.folderSummaries {
        transaction.resetPeerGroupSummary(groupId: groupId, namespace: Namespaces.Message.Cloud, summary: summary)
    }
}

func fetchCallListHole(network: Network, postbox: Postbox, accountPeerId: PeerId, holeIndex: MessageIndex, limit: Int32 = 100) -> Signal<Void, NoError> {
    let offset: Signal<(Int32, Int32, Api.InputPeer), NoError>
    offset = single((holeIndex.timestamp, min(holeIndex.id.id, Int32.max - 1) + 1, Api.InputPeer.inputPeerEmpty), NoError.self)
    return offset
    |> mapToSignal { (timestamp, id, peer) -> Signal<Void, NoError> in
        let searchResult = network.request(Api.functions.messages.search(flags: 0, peer: .inputPeerEmpty, q: "", fromId: nil, savedPeerId: nil, savedReaction: nil, topMsgId: nil, filter: .inputMessagesFilterPhoneCalls(.init(flags: 0)), minDate: 0, maxDate: holeIndex.timestamp, offsetId: 0, addOffset: 0, limit: limit, maxId: holeIndex.id.id, minId: 0, hash: 0))
        |> retryRequest
        |> mapToSignal { result -> Signal<Void, NoError> in
            let messages: [Api.Message]
            let chats: [Api.Chat]
            let users: [Api.User]
            switch result {
                case let .messages(messagesData):
                    let (apiMessages, _, apiChats, apiUsers) = (messagesData.messages, messagesData.topics, messagesData.chats, messagesData.users)
                    messages = apiMessages
                    chats = apiChats
                    users = apiUsers
                case let .messagesSlice(messagesSliceData):
                    let (apiMessages, apiChats, apiUsers) = (messagesSliceData.messages, messagesSliceData.chats, messagesSliceData.users)
                    messages = apiMessages
                    chats = apiChats
                    users = apiUsers
                case let .channelMessages(channelMessagesData):
                    let (apiMessages, apiTopics, apiChats, apiUsers) = (channelMessagesData.messages, channelMessagesData.topics, channelMessagesData.chats, channelMessagesData.users)
                    messages = apiMessages
                    let _ = apiTopics
                    chats = apiChats
                    users = apiUsers
                case .messagesNotModified:
                    messages = []
                    chats = []
                    users = []
            }
            return postbox.transaction { transaction -> Void in
                var storeMessages: [StoreMessage] = []
                var topIndex: MessageIndex?
                
                let parsedPeers = AccumulatedPeers(transaction: transaction, chats: chats, users: users)
                
                for message in messages {
                    var peerIsForum = false
                    if let peerId = message.peerId, let peer = parsedPeers.get(peerId), peer.isForumOrMonoForum {
                        peerIsForum = true
                    }
                    if let storeMessage = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: peerIsForum) {
                        storeMessages.append(storeMessage)
                        if let index = storeMessage.index, topIndex == nil || index < topIndex! {
                            topIndex = index
                        }
                    }
                }
                
                var updatedIndex: MessageIndex?
                if let topIndex = topIndex {
                    updatedIndex = topIndex.globalPredecessor()
                }
                
                transaction.replaceGlobalMessageTagsHole(globalTags: [.Calls, .MissedCalls], index: holeIndex, with: updatedIndex, messages: storeMessages)
                
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
            }
        }
        return searchResult
    }
}

/// A message as it now stands, to write back unchanged: a rewrite always counts as an update, so views redraw it.
func storeMessageRewritingCurrent(_ message: Message) -> StoreMessage {
    return StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: message.author?.id, text: message.text, attributes: message.attributes, media: message.media)
}
