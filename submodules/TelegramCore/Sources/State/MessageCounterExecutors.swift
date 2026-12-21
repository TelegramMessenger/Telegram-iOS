import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
internal import TelegramApi

/// The unread counters' executors, shared by both sync paths (unread counters plan 3, Task 8): a confirmation of chat
/// keys (`getPeerDialogs`) or of one forum's topic keys (`getForumTopicsByID`), and a fill of a key's hole (`getUnread*`),
/// each as a request half and a write half; a read-all's request (`read*`), which the old path's loops send themselves
/// and the core path's counters machine through the halves below (Task 10). The old path runs them back to back (`MessageCounterConfirmations`,
/// `fillMessageCounterHole`), retrying transient errors until a definite answer; on the core path the counters machine
/// sends a request once (`MessageCounterSend.once`), its failure classified, and commits the answer later.

/// How a counter request goes out.
enum MessageCounterSend {
    /// Transient errors asked again until a definite answer (the old path).
    case retrying
    /// Once: a failure comes back classified (the core path; its machine backs off).
    case once
}

enum MessageCounterSent<T> {
    case answered(T)
    case definite(MTRpcError)
    case transient(MTRpcError)
}

func sendMessageCounterRequest<T>(_ request: Signal<T, MTRpcError>, mode: MessageCounterSend, logTag: String, describe: @escaping () -> String) -> Signal<MessageCounterSent<T>, NoError> {
    switch mode {
    case .retrying:
        return requestRetryingTransientErrors(request, logTag: logTag, describe: describe)
        |> map { MessageCounterSent.answered($0) }
        |> `catch` { error -> Signal<MessageCounterSent<T>, NoError> in
            return .single(.definite(error))
        }
    case .once:
        return request
        |> map { MessageCounterSent.answered($0) }
        |> `catch` { error -> Signal<MessageCounterSent<T>, NoError> in
            if historyFillRequestErrorIsDefinite(error) {
                Logger.shared.log(logTag, "\(describe()): \(error.errorCode) \(error.errorDescription ?? ""), a definite answer")
                return .single(.definite(error))
            }
            Logger.shared.log(logTag, "\(describe()): \(error.errorCode) \(error.errorDescription ?? ""), transient (the machine backs off)")
            return .single(.transient(error))
        }
    }
}

// MARK: - Confirmations

/// A confirmation's answer for a batch of keys: what the server said, and the keys' versions when it went out.
struct MessageCounterConfirmationAnswer {
    enum Result {
        case chats(Api.messages.PeerDialogs)
        case topics(peerId: PeerId, Api.messages.ForumTopics)
    }

    let keys: [MessageCounterKey]
    let versions: [MessageCounterKey: Int32?]
    let sentAt: Double
    let result: Result
}

/// A confirmation's request half: the answers (several after a definite error split a chat batch in halves), the keys a
/// definite error ended (one chat's, or one forum's), or a transient failure (`.once`: the whole batch, asked again).
enum MessageCounterConfirmationRequest {
    case answered([MessageCounterConfirmationAnswer], ended: [MessageCounterKey])
    case transient
}

/// The request half of a confirmation of `keys`: chat keys (no thread) go in one `getPeerDialogs`, whose definite error
/// splits the batch in halves until one chat is left, whose keys end; one forum's topic keys in one
/// `getForumTopicsByID`, whose definite error ends them all (a monoforum's are not asked).
func requestMessageCounterConfirmation(postbox: Postbox, network: Network, keys: [MessageCounterKey], mode: MessageCounterSend) -> Signal<MessageCounterConfirmationRequest, NoError> {
    let topicKeys = keys.filter { $0.threadId != nil }
    if let peerId = topicKeys.first?.peerId {
        return requestMessageCounterTopics(postbox: postbox, network: network, peerId: peerId, keys: topicKeys.filter { $0.peerId == peerId }, mode: mode)
    }
    return requestMessageCounterChats(postbox: postbox, network: network, keys: keys, mode: mode)
}

private func requestMessageCounterChats(postbox: Postbox, network: Network, keys: [MessageCounterKey], mode: MessageCounterSend) -> Signal<MessageCounterConfirmationRequest, NoError> {
    return postbox.transaction { transaction -> (peers: [Api.InputDialogPeer], versions: [MessageCounterKey: Int32?], unaddressable: [MessageCounterKey]) in
        var inputPeers: [Api.InputDialogPeer] = []
        var seen = Set<PeerId>()
        var versions: [MessageCounterKey: Int32?] = [:]
        var unaddressable: [MessageCounterKey] = []
        for key in keys {
            guard let inputPeer = transaction.getPeer(key.peerId).flatMap(apiInputPeer) else {
                unaddressable.append(key)
                continue
            }
            if seen.insert(key.peerId).inserted {
                inputPeers.append(.inputDialogPeer(.init(peer: inputPeer)))
            }
            versions[key] = transaction.getMessageCounterVersion(key)
        }
        return (inputPeers, versions, unaddressable)
    }
    |> mapToSignal { prepared -> Signal<MessageCounterConfirmationRequest, NoError> in
        // A key whose chat cannot be addressed (no stored peer) ends, as a definite error's do: neither path asks it
        // again until it comes on screen again.
        if prepared.peers.isEmpty {
            return .single(.answered([], ended: prepared.unaddressable))
        }
        let unaddressable = Set(prepared.unaddressable)
        let addressable = keys.filter { !unaddressable.contains($0) }
        let sentAt = FetchedAnswerAge.now()
        return sendMessageCounterRequest(network.request(Api.functions.messages.getPeerDialogs(peers: prepared.peers)), mode: mode, logTag: "MessageCounterConfirmation", describe: { "messages.getPeerDialogs of \(prepared.peers.count) chats" })
        |> mapToSignal { sent -> Signal<MessageCounterConfirmationRequest, NoError> in
            switch sent {
            case let .answered(result):
                return .single(.answered([MessageCounterConfirmationAnswer(keys: addressable, versions: prepared.versions, sentAt: sentAt, result: .chats(result))], ended: prepared.unaddressable))
            case .transient:
                return .single(.transient)
            case .definite:
                let peerIds = Array(Set(keys.map { $0.peerId })).sorted()
                guard peerIds.count > 1 else {
                    return .single(.answered([], ended: keys))
                }
                let first = Set(peerIds[0 ..< peerIds.count / 2])
                return combineLatest(requestMessageCounterChats(postbox: postbox, network: network, keys: keys.filter { first.contains($0.peerId) }, mode: mode), requestMessageCounterChats(postbox: postbox, network: network, keys: keys.filter { !first.contains($0.peerId) }, mode: mode))
                |> map { lhs, rhs -> MessageCounterConfirmationRequest in
                    switch (lhs, rhs) {
                    case let (.answered(lhsAnswers, lhsEnded), .answered(rhsAnswers, rhsEnded)):
                        return .answered(lhsAnswers + rhsAnswers, ended: lhsEnded + rhsEnded)
                    default:
                        return .transient
                    }
                }
                |> take(1)
            }
        }
    }
}

private func requestMessageCounterTopics(postbox: Postbox, network: Network, peerId: PeerId, keys: [MessageCounterKey], mode: MessageCounterSend) -> Signal<MessageCounterConfirmationRequest, NoError> {
    return postbox.transaction { transaction -> (inputPeer: Api.InputPeer, topics: [Int32], versions: [MessageCounterKey: Int32?])? in
        guard let peer = transaction.getPeer(peerId), peer.isForum, !peer.isMonoForum, let inputPeer = apiInputPeer(peer) else {
            return nil
        }
        var topics: [Int32] = []
        var versions: [MessageCounterKey: Int32?] = [:]
        for key in keys {
            guard let threadId = key.threadId else {
                continue
            }
            let topic = Int32(clamping: threadId)
            if !topics.contains(topic) {
                topics.append(topic)
            }
            versions[key] = transaction.getMessageCounterVersion(key)
        }
        return topics.isEmpty ? nil : (inputPeer, topics, versions)
    }
    |> mapToSignal { prepared -> Signal<MessageCounterConfirmationRequest, NoError> in
        guard let prepared else {
            // No forum to ask (a channel that is no forum, a monoforum, no stored peer): the keys end, as a definite
            // error's do, until they come on screen again.
            return .single(.answered([], ended: keys))
        }
        let sentAt = FetchedAnswerAge.now()
        return sendMessageCounterRequest(network.request(Api.functions.messages.getForumTopicsByID(peer: prepared.inputPeer, topics: prepared.topics)), mode: mode, logTag: "MessageCounterConfirmation", describe: { "messages.getForumTopicsByID of \(prepared.topics.count) topics" })
        |> map { sent -> MessageCounterConfirmationRequest in
            switch sent {
            case let .answered(result):
                return .answered([MessageCounterConfirmationAnswer(keys: keys, versions: prepared.versions, sentAt: sentAt, result: .topics(peerId: peerId, result))], ended: [])
            case .transient:
                return .transient
            case .definite:
                return .answered([], ended: keys)
            }
        }
    }
}

/// The write half of a confirmation: the answer's top messages stored as a history fill's, and each key whose version is
/// still the send's written as a page (`writeServerMessageCounter`); a chat or topic the answer does not list counts
/// nothing. The keys to ask again: the raced ones (an update touched them while the request was in flight; they took
/// nothing) and the ones a pending read left unconfirmed.
func writeMessageCounterConfirmation(postbox: Postbox, network: Network, accountPeerId: PeerId, answer: MessageCounterConfirmationAnswer) -> Signal<[MessageCounterKey], NoError> {
    switch answer.result {
    case let .chats(result):
        guard case let .peerDialogs(peerDialogsData) = result else {
            return .single([])
        }
        // The answer's pts for the drift log: a channel's dialog carries its own, other chats the account's.
        let accountPts: Int32
        switch peerDialogsData.state {
        case let .state(stateData):
            accountPts = stateData.pts
        }
        return postbox.transaction { transaction -> (peers: AccumulatedPeers, counts: [PeerId: (top: Int32, counters: ServerMessageCounters)], channelPts: [PeerId: Int32], topMessages: [StoreMessage]) in
            let peers = AccumulatedPeers(transaction: transaction, chats: peerDialogsData.chats, users: peerDialogsData.users)
            var counts: [PeerId: (top: Int32, counters: ServerMessageCounters)] = [:]
            var channelPts: [PeerId: Int32] = [:]
            for dialog in peerDialogsData.dialogs {
                if case let .dialog(dialogData) = dialog {
                    counts[dialogData.peer.peerId] = (dialogData.topMessage, ServerMessageCounters(mentions: dialogData.unreadMentionsCount, reactions: dialogData.unreadReactionsCount, pollVotes: dialogData.unreadPollVotesCount))
                    if let pts = dialogData.pts {
                        channelPts[dialogData.peer.peerId] = pts
                    }
                }
            }
            var topMessages: [StoreMessage] = []
            for apiMessage in peerDialogsData.messages {
                guard let peerId = apiMessage.peerId, let count = counts[peerId], apiMessage.id(namespace: Namespaces.Message.Cloud)?.id == count.top else {
                    continue
                }
                let isForum = (transaction.getPeer(peerId) ?? peers.get(peerId))?.isForumOrMonoForum ?? false
                if let message = StoreMessage(apiMessage: apiMessage, accountPeerId: accountPeerId, peerIsForum: isForum) {
                    topMessages.append(message)
                }
            }
            return (peers, counts, channelPts, topMessages)
        }
        |> mapToSignal { parsed -> Signal<[MessageCounterKey], NoError> in
            // Stored as a history fill stores: a top message of a forum topic not stored resolves the topic first (topic
            // headers read the thread info while drawing), its reply target with it.
            return withResolvedAssociatedMessages(postbox: postbox, source: .network(network), accountPeerId: accountPeerId, parsedPeers: parsed.peers, storeMessages: parsed.topMessages, resolveThreads: true, { transaction, additionalPeers, additionalMessages -> [MessageCounterKey] in
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsed.peers.union(with: additionalPeers))
                // Raced keys first (storing the top messages below moves a key's version too): not written, left as they
                // are, asked again.
                let (answered, raced) = messageCounterUnraced(transaction: transaction, keys: answer.keys, versions: answer.versions)
                // Drift, read before the top messages are stored (one inside a key's hole unconfirms it).
                for key in answered {
                    let count = parsed.counts[key.peerId]?.counters.count(key.kind) ?? 0
                    if let drift = messageCounterDrift(transaction: transaction, key: key, serverCount: count, answerPts: key.peerId.namespace == Namespaces.Peer.CloudChannel ? parsed.channelPts[key.peerId] : accountPts) {
                        Logger.shared.log("MessageCounterDrift", drift.description)
                    }
                }
                let _ = transaction.addMessages(fetchedMessagesWithRecentEdits(transaction: transaction, messages: fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: parsed.topMessages + additionalMessages, logTag: "MessageCounterConfirmation", logPrefix: "confirmation, top messages"), since: answer.sentAt, logTag: "MessageCounterConfirmation", logPrefix: "confirmation, top messages"), location: .Random)
                // A chat the answer lists no dialog for (no message left) has nothing unseen. A channel's answer ahead of
                // its stored state is noted (D5).
                for key in answered {
                    let count = parsed.counts[key.peerId] ?? (top: 0, counters: ServerMessageCounters(mentions: 0, reactions: 0, pollVotes: 0))
                    writeServerMessageCounter(transaction: transaction, peerId: key.peerId, threadId: nil, counterKind: key.kind, topMessageId: count.top, count: count.counters.count(key.kind), kind: .page, aheadPts: messageCounterAheadPts(transaction: transaction, peerId: key.peerId, answerPts: parsed.channelPts[key.peerId]))
                }
                return raced + messageCounterUnconfirmed(transaction: transaction, keys: answered)
            })
        }
    case let .topics(peerId, result):
        let fetched = FetchedForumThreads(forumTopics: result)
        return postbox.transaction { transaction -> AccumulatedPeers in
            return AccumulatedPeers(transaction: transaction, chats: fetched.chats, users: fetched.users)
        }
        |> mapToSignal { parsedPeers -> Signal<[MessageCounterKey], NoError> in
            var counts: [Int64: (top: Int32, counters: ServerMessageCounters)] = [:]
            for item in fetched.items {
                if case let .forum(topic) = item, case let .forumTopic(topicData) = topic {
                    counts[Int64(topicData.id)] = (topicData.topMessage, ServerMessageCounters(mentions: topicData.unreadMentionsCount, reactions: topicData.unreadReactionsCount, pollVotes: topicData.unreadPollVotesCount))
                }
            }
            var topMessages: [StoreMessage] = []
            for apiMessage in fetched.messages {
                if let message = StoreMessage(apiMessage: apiMessage, accountPeerId: accountPeerId, peerIsForum: true), let threadId = message.threadId, case let .Id(id) = message.id, counts[threadId]?.top == id.id {
                    topMessages.append(message)
                }
            }
            // Stored as a history fill stores (reply targets and stories first). The topics are the ones asked, which the
            // topic list on screen has stored: none is resolved again.
            return withResolvedAssociatedMessages(postbox: postbox, source: .network(network), accountPeerId: accountPeerId, parsedPeers: parsedPeers, storeMessages: topMessages, resolveThreads: false, { transaction, additionalPeers, additionalMessages -> [MessageCounterKey] in
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers.union(with: additionalPeers))
                // Raced keys first (storing the top messages below moves a key's version too): not written.
                let (answered, raced) = messageCounterUnraced(transaction: transaction, keys: answer.keys.filter { $0.threadId != nil }, versions: answer.versions)
                // Drift, read before the top messages are stored (one inside a key's hole unconfirms it).
                for key in answered {
                    if let threadId = key.threadId, let drift = messageCounterDrift(transaction: transaction, key: key, serverCount: counts[threadId]?.counters.count(key.kind) ?? 0, answerPts: result.payload.pts) {
                        Logger.shared.log("MessageCounterDrift", drift.description)
                    }
                }
                let _ = transaction.addMessages(fetchedMessagesWithRecentEdits(transaction: transaction, messages: fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: topMessages + additionalMessages, logTag: "MessageCounterConfirmation", logPrefix: "topic confirmation, top messages"), since: answer.sentAt, logTag: "MessageCounterConfirmation", logPrefix: "topic confirmation, top messages"), location: .Random)
                // A topic the answer does not list (deleted) has nothing unseen. An answer ahead of the channel's stored
                // state is noted (D5).
                let aheadPts = messageCounterAheadPts(transaction: transaction, peerId: peerId, answerPts: result.payload.pts)
                for key in answered {
                    if let threadId = key.threadId {
                        let count = counts[threadId] ?? (top: 0, counters: ServerMessageCounters(mentions: 0, reactions: 0, pollVotes: 0))
                        writeServerMessageCounter(transaction: transaction, peerId: peerId, threadId: threadId, counterKind: key.kind, topMessageId: count.top, count: count.counters.count(key.kind), kind: .page, aheadPts: aheadPts)
                    }
                }
                return raced + messageCounterUnconfirmed(transaction: transaction, keys: answered)
            })
        }
    }
}

/// The keys whose version is still the one recorded at the send, and the raced rest.
private func messageCounterUnraced(transaction: Transaction, keys: [MessageCounterKey], versions: [MessageCounterKey: Int32?]) -> (answered: [MessageCounterKey], raced: [MessageCounterKey]) {
    var answered: [MessageCounterKey] = []
    var raced: [MessageCounterKey] = []
    for key in keys {
        guard let asked = versions[key] else {
            continue
        }
        if transaction.getMessageCounterVersion(key) == asked {
            answered.append(key)
        } else {
            raced.append(key)
        }
    }
    return (answered, raced)
}

/// The keys with stats that are unconfirmed.
private func messageCounterUnconfirmed(transaction: Transaction, keys: [MessageCounterKey]) -> [MessageCounterKey] {
    return keys.filter { transaction.getMessageCounterStats($0)?.confirmed == false }
}

// MARK: - Fills

/// A fill's answer: the page, the hole it was asked for, the key's version when it went out.
struct MessageCounterFillAnswer {
    let key: MessageCounterKey
    let hole: ClosedRange<MessageId.Id>
    let limit: Int32
    let version: Int32?
    let sentAt: Double
    let peerIsForum: Bool
    let result: Api.messages.Messages
}

enum MessageCounterFillRequest {
    /// Nothing to ask (no peer, no hole) or a definite answer: the fill ends.
    case none
    case answered(MessageCounterFillAnswer)
    case transient
}

/// The request half of a fill (the spec's "Jump to the next unseen"): one `getUnreadMentions` / `getUnreadReactions` /
/// `getUnreadPollVotes` page of `hole` (the key's lowest hole when nil) from its bottom (`add_offset` −limit, `max_id`
/// its top + 1, `min_id` its bottom − 1, the thread's topic or saved peer).
func requestMessageCounterFill(postbox: Postbox, network: Network, key: MessageCounterKey, hole: ClosedRange<MessageId.Id>?, limit: Int32, mode: MessageCounterSend) -> Signal<MessageCounterFillRequest, NoError> {
    return postbox.transaction { transaction -> (peer: Peer, request: Signal<Api.messages.Messages, MTRpcError>, hole: ClosedRange<MessageId.Id>, version: Int32?)? in
        guard let peer = transaction.getPeer(key.peerId), let inputPeer = apiInputPeer(peer) else {
            return nil
        }
        guard let hole = hole ?? transaction.getMessageCounterHoles(key).sorted(by: { $0.lowerBound < $1.lowerBound }).first else {
            return nil
        }
        let offsetId = hole.lowerBound <= 1 ? 1 : hole.lowerBound - 1
        let addOffset = -limit
        let maxId = hole.upperBound + 1
        let minId = hole.lowerBound - 1
        var topMsgId: Int32?
        var savedPeerId: Api.InputPeer?
        if let threadId = key.threadId {
            if peer.isMonoForum {
                savedPeerId = transaction.getPeer(PeerId(threadId)).flatMap(apiInputPeer)
            } else {
                topMsgId = Int32(clamping: threadId)
            }
        }
        let request: Signal<Api.messages.Messages, MTRpcError>
        if key.kind == .mention {
            request = network.request(Api.functions.messages.getUnreadMentions(flags: topMsgId != nil ? (1 << 0) : 0, peer: inputPeer, topMsgId: topMsgId, offsetId: offsetId, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId))
        } else if key.kind == .reaction {
            var flags: Int32 = 0
            if topMsgId != nil {
                flags |= 1 << 0
            }
            if savedPeerId != nil {
                flags |= 1 << 1
            }
            request = network.request(Api.functions.messages.getUnreadReactions(flags: flags, peer: inputPeer, topMsgId: topMsgId, savedPeerId: savedPeerId, offsetId: offsetId, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId))
        } else {
            request = network.request(Api.functions.messages.getUnreadPollVotes(flags: topMsgId != nil ? (1 << 0) : 0, peer: inputPeer, topMsgId: topMsgId, offsetId: offsetId, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId))
        }
        return (peer, request, hole, transaction.getMessageCounterVersion(key))
    }
    |> mapToSignal { prepared -> Signal<MessageCounterFillRequest, NoError> in
        guard let prepared else {
            return .single(.none)
        }
        let sentAt = FetchedAnswerAge.now()
        return sendMessageCounterRequest(prepared.request, mode: mode, logTag: "MessageCounterFill", describe: { "getUnread page of \(key)" })
        |> map { sent -> MessageCounterFillRequest in
            switch sent {
            case let .answered(result):
                return .answered(MessageCounterFillAnswer(key: key, hole: prepared.hole, limit: limit, version: prepared.version, sentAt: sentAt, peerIsForum: prepared.peer.isForumOrMonoForum, result: result))
            case .transient:
                return .transient
            case .definite:
                return .none
            }
        }
    }
}

/// The write half of a fill: the page's messages stored as a history fill's (a forum's unknown topics, reply targets and
/// stories resolved first, `withResolvedAssociatedMessages`) and its ids the key's members over what it covers: the
/// whole hole when the page is shorter than its limit, else from the hole's bottom up to its highest id of the key,
/// nothing when it lists none in the hole (`fillMessageCounterPage`); the page's count is the key's, confirmed, unless a
/// local read is pending. Nothing at all under a stored read-all of the key, its messages not stored either (the read-all
/// settles it; a page taken before the server read all is stale: unread counters plan 3, a race the counters world
/// found). True when the page raced a
/// change of the key (it wrote nothing; asked again).
func writeMessageCounterFill(postbox: Postbox, network: Network, accountPeerId: PeerId, answer: MessageCounterFillAnswer) -> Signal<Bool, NoError> {
    let key = answer.key
    let apiMessages: [Api.Message]
    let chats: [Api.Chat]
    let users: [Api.User]
    let count: Int32
    var answerPts: Int32?
    switch answer.result {
    case let .messages(messagesData):
        apiMessages = messagesData.messages
        chats = messagesData.chats
        users = messagesData.users
        count = Int32(messagesData.messages.count)
    case let .messagesSlice(messagesSliceData):
        apiMessages = messagesSliceData.messages
        chats = messagesSliceData.chats
        users = messagesSliceData.users
        count = messagesSliceData.count
    case let .channelMessages(channelMessagesData):
        apiMessages = channelMessagesData.messages
        chats = channelMessagesData.chats
        users = channelMessagesData.users
        count = channelMessagesData.count
        answerPts = channelMessagesData.pts
    case .messagesNotModified:
        return .single(false)
    }
    return postbox.transaction { transaction -> (peers: AccumulatedPeers, messages: [StoreMessage]) in
        let peers = AccumulatedPeers(transaction: transaction, chats: chats, users: users)
        return (peers, apiMessages.compactMap { StoreMessage(apiMessage: $0, accountPeerId: accountPeerId, peerIsForum: answer.peerIsForum) })
    }
    |> mapToSignal { parsed -> Signal<Bool, NoError> in
        // Stored as a history fill stores: a forum's messages of unknown topics resolve first (topic headers read the
        // thread info while drawing), their reply targets and stories with them.
        return withResolvedAssociatedMessages(postbox: postbox, source: .network(network), accountPeerId: accountPeerId, parsedPeers: parsed.peers, storeMessages: parsed.messages, resolveThreads: answer.peerIsForum, { transaction, additionalPeers, additionalMessages -> Bool in
            if transaction.getMessageCounterVersion(key) != answer.version {
                Logger.shared.log("MessageCounterFill", "\(key) moved while its page was in flight; asking again")
                return true
            }
            // Under a read-all queued here the page stores nothing either: its messages, unseen as the server had them
            // before it read all, would count again through the message table.
            if messageCounterHasQueuedReadAll(transaction: transaction, key: key) {
                Logger.shared.log("MessageCounterFill", "\(key) has a read-all queued; the page takes nothing")
                return false
            }
            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsed.peers.union(with: additionalPeers))
            let toStore = fetchedMessagesWithRecentEdits(transaction: transaction, messages: fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: parsed.messages + additionalMessages, logTag: "MessageCounterFill", logPrefix: "counter fill"), since: answer.sentAt, logTag: "MessageCounterFill", logPrefix: "counter fill")
            let _ = transaction.addMessages(toStore, location: .Random)
            var pageIds: [MessageId.Id] = []
            for message in parsed.messages {
                if case let .Id(id) = message.id, id.peerId == key.peerId, key.threadId == nil || message.threadId == key.threadId {
                    pageIds.append(id.id)
                }
            }
            // A short page covers the whole hole; a full one (the hole's oldest), from the hole's bottom up to its highest
            // id of the key; a full one with no id of the key in the hole, nothing. The page's count is taken only when no
            // hole of the key is left after it (unread counters plan 5): with one left, the server's count already counts
            // a push in flight on an id the index knows outside the range, which would count again when applied; the key
            // keeps its count, which its next confirmation sets (the page's messages stored in its hole unconfirm it when
            // they count).
            let covered: ClosedRange<MessageId.Id>?
            if apiMessages.count < Int(answer.limit) {
                covered = answer.hole
            } else if let highest = pageIds.filter({ answer.hole.contains($0) }).max() {
                covered = answer.hole.lowerBound ... highest
            } else {
                covered = nil
            }
            guard let covered else {
                Logger.shared.log("MessageCounterFill", "\(key): a full page lists none of its ids in \(answer.hole); covering nothing")
                return false
            }
            let holeLeft = transaction.getMessageCounterHoles(key).contains { $0.lowerBound < covered.lowerBound || $0.upperBound > covered.upperBound }
            fillMessageCounterPage(transaction: transaction, key: key, range: covered, pageIds: pageIds, count: holeLeft || messageCounterHasPendingLocalRead(transaction: transaction, key: key) ? nil : count)
            // A channel's page ahead of its stored state counts updates still on their way: a change of the key before the
            // store catches up forgets it (confirmed means exact, D5).
            if let aheadPts = messageCounterAheadPts(transaction: transaction, peerId: key.peerId, answerPts: answerPts) {
                transaction.noteMessageCounterWriteAhead(key, answerPts: aheadPts)
            }
            return false
        })
    }
}

// MARK: - Read-alls

/// The operation log a read-all of `kind` is queued in (`SynchronizeMarkAllUnseen…`).
func messageCounterReadAllTag(_ kind: MessageCounterKind) -> PeerOperationLogTag {
    if kind == .mention {
        return OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages
    } else if kind == .reaction {
        return OperationLogTags.SynchronizeMarkAllUnseenReactions
    } else {
        return OperationLogTags.SynchronizeMarkAllUnseenPollVotes
    }
}

/// A read-all the log holds: its entry, and the version its read left on the key (nil: queued before counters, which
/// confirms nothing).
struct MessageCounterStoredReadAll: Equatable {
    let tagLocalIndex: Int32
    let version: Int32?
}

/// The key of a read-all log entry of `kind`, and what it carries; nil for contents of another type.
func messageCounterStoredReadAll(peerId: PeerId, tagLocalIndex: Int32, contents: PostboxCoding, kind: MessageCounterKind) -> (key: MessageCounterKey, readAll: MessageCounterStoredReadAll)? {
    let threadId: Int64?
    let version: Int32?
    if kind == .mention {
        guard let operation = contents as? SynchronizeMarkAllUnseenPersonalMessagesOperation else {
            return nil
        }
        threadId = operation.threadId
        version = operation.counterVersion
    } else {
        guard let operation = contents as? SynchronizeMarkAllUnseenReactionsOperation else {
            return nil
        }
        threadId = operation.threadId
        version = operation.counterVersion
    }
    return (MessageCounterKey(peerId: peerId, threadId: threadId, kind: kind), MessageCounterStoredReadAll(tagLocalIndex: tagLocalIndex, version: version))
}

/// The read-all of `key` the log holds now: the newest (the adders keep one per chat or thread).
func messageCounterStoredReadAll(transaction: Transaction, key: MessageCounterKey) -> MessageCounterStoredReadAll? {
    var result: MessageCounterStoredReadAll?
    transaction.operationLogEnumerateEntries(peerId: key.peerId, tag: messageCounterReadAllTag(key.kind), { entry in
        if let found = messageCounterStoredReadAll(peerId: key.peerId, tagLocalIndex: entry.tagLocalIndex, contents: entry.contents, kind: key.kind), found.key == key, found.readAll.tagLocalIndex >= (result?.tagLocalIndex ?? Int32.min) {
            result = found.readAll
        }
        return true
    })
    return result
}

/// The read-all request of `key`: `messages.readMentions` / `readReactions` / `readPollVotes` of the chat or of its
/// thread (a topic's `top_msg_id`; a monoforum thread's saved peer, which only the reactions' request carries). Nil when
/// the chat cannot be addressed, or for a monoforum thread's mentions (it keeps none).
func messageCounterReadAllRequest(transaction: Transaction, network: Network, key: MessageCounterKey) -> Signal<Api.messages.AffectedHistory, MTRpcError>? {
    guard let peer = transaction.getPeer(key.peerId), let inputPeer = apiInputPeer(peer) else {
        return nil
    }
    var flags: Int32 = 0
    var topMsgId: Int32?
    var savedPeerId: Api.InputPeer?
    if let threadId = key.threadId {
        if peer.isMonoForum {
            if key.kind == .mention {
                return nil
            }
            if let subPeerId = transaction.getPeer(PeerId(threadId)).flatMap(apiInputPeer) {
                flags |= 1 << 1
                savedPeerId = subPeerId
            }
        } else {
            flags |= 1 << 0
            topMsgId = Int32(clamping: threadId)
        }
    }
    if key.kind == .mention {
        return network.request(Api.functions.messages.readMentions(flags: flags, peer: inputPeer, topMsgId: topMsgId))
    } else if key.kind == .reaction {
        return network.request(Api.functions.messages.readReactions(flags: flags, peer: inputPeer, topMsgId: topMsgId, savedPeerId: savedPeerId))
    } else {
        return network.request(Api.functions.messages.readPollVotes(flags: flags, peer: inputPeer, topMsgId: topMsgId))
    }
}

/// A read-all answer's pts: a channel's is the channel's, any other chat's the account's.
func messageCounterReadAllPtsGroup(peerId: PeerId, pts: Int32, ptsCount: Int32) -> UpdateGroup {
    if peerId.namespace == Namespaces.Peer.CloudChannel {
        return .updateChannelPts(channelId: peerId.id._internalGetInt64Value(), pts: pts, ptsCount: ptsCount)
    }
    return .updatePts(pts: pts, ptsCount: ptsCount)
}

/// A read-all's request half on the core path: the read-all the log holds for the key, read in the transaction the
/// request goes out from (what its commit removes), and the server's answer, or the failure classified (sent once).
enum MessageCounterReadAllRequest {
    case answered(Api.messages.AffectedHistory, MessageCounterStoredReadAll)
    case definite(MTRpcError, MessageCounterStoredReadAll)
    case transient
    /// Nothing sent: the log holds none for the key (nil), or its chat cannot be addressed.
    case unsent(MessageCounterStoredReadAll?)
}

func requestMessageCounterReadAll(postbox: Postbox, network: Network, key: MessageCounterKey) -> Signal<MessageCounterReadAllRequest, NoError> {
    return postbox.transaction { transaction -> (MessageCounterStoredReadAll?, Signal<Api.messages.AffectedHistory, MTRpcError>?) in
        guard let stored = messageCounterStoredReadAll(transaction: transaction, key: key) else {
            return (nil, nil)
        }
        return (stored, messageCounterReadAllRequest(transaction: transaction, network: network, key: key))
    }
    |> mapToSignal { stored, request -> Signal<MessageCounterReadAllRequest, NoError> in
        guard let stored, let request else {
            return .single(.unsent(stored))
        }
        return sendMessageCounterRequest(request, mode: .once, logTag: "SynchronizeMarkAllUnseen", describe: { "\(key): read all" })
        |> map { sent -> MessageCounterReadAllRequest in
            switch sent {
            case let .answered(answer):
                return .answered(answer, stored)
            case let .definite(error):
                return .definite(error, stored)
            case .transient:
                return .transient
            }
        }
    }
}

/// A read-all's write half, once the server read everything (`acknowledged`) or ended it (a definite answer, or nothing
/// to send): the read-all the request covered (`stored`) leaves the log, ending its key's guard. Acknowledged, the key is
/// confirmed if nothing moved it since (`confirmMessageCounterReadAll`), unless a newer read-all of the key was stored
/// meanwhile: its own acknowledgement confirms the key (this one's would move the version that one carries). Returns
/// that newer one, to be sent in its turn.
func endMessageCounterReadAll(postbox: Postbox, key: MessageCounterKey, stored: MessageCounterStoredReadAll?, acknowledged: Bool) -> Signal<MessageCounterStoredReadAll?, NoError> {
    return postbox.transaction { transaction -> MessageCounterStoredReadAll? in
        if let stored {
            let _ = transaction.operationLogRemoveEntry(peerId: key.peerId, tag: messageCounterReadAllTag(key.kind), tagLocalIndex: stored.tagLocalIndex)
        }
        let remaining = messageCounterStoredReadAll(transaction: transaction, key: key)
        if acknowledged, let stored, remaining == nil {
            confirmMessageCounterReadAll(transaction: transaction, key: key, version: stored.version)
        }
        return remaining
    }
}
