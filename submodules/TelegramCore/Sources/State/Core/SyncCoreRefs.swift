import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

// The reference follow-ups on the core path (M7b, the plan's "M7b addendum", approved 2026-11-03). A commit (a pushed
// batch, a difference slice, a channel commit, a chat-list page, the account reset, a history fill) stores its messages
// first; what they reference and the store lacks (a reply target, another referenced message, a story, a custom emoji
// file) is written, in the commit's own transaction, to `PreferencesKeys.pendingSyncReferences` (A4: a kill after the
// commit advanced pts loses nothing), and the sources that will draw a skeleton are registered in
// `PendingMessageReferences`. A topic whose info a resolve could not get stays in `PreferencesKeys.pendingForumThreadInfos`
// as before, and the core fetches it too (A8). The host (`SyncCoreHost`) watches both entries and feeds the reference
// follow-ups' machine (`SyncCore/Refs/`) a want per key at a generation; the machine sends at most three requests at
// once, visible keys first, the oldest first within a class, and retries with the account's backoff; a definite answer
// ends a generation, logged. Each commit is one transaction: an answer older than the record of recent deletions keeps
// one is not stored (`tooOld`, asked again); otherwise each found target is written only where the store holds none and
// the app did not delete it lately (absent-only writes through `fetchedMessagesWithoutRecentDeletions` and
// `fetchedMessagesWithRecentEdits`), the settled items leave the persisted entries, their skeletons are released and
// their sources redrawn. Two kinds still resolve before their commit (A2): chat infos needed for listing, and a message
// of a topic neither stored nor in the answer (`resolveForumThreads`).

/// What is still to be fetched for messages stored first.
struct PendingSyncReferences: Codable, Equatable {
    struct Item: Codable, Hashable {
        /// `SyncCoreRefsKind`'s index: 0 a reply target, 1 another referenced message, 2 a story, 4 a custom emoji file.
        var kind: Int32
        /// The key's chat: the source's (a reply target is asked by its source), the target's, the story's owner; 0 for
        /// emoji.
        var keyPeer: Int64
        var sourcePeer: Int64
        var sourceNamespace: Int32
        var sourceId: Int32
        /// A target message's id, a story's id or an emoji file's id.
        var target: Int64
        /// A target message's or a story's peer.
        var targetPeer: Int64
        /// The source is on screen when it was stored (an open chat, a first page chat's top message).
        var visible: Bool

        var source: MessageId {
            return MessageId(peerId: PeerId(self.sourcePeer), namespace: self.sourceNamespace, id: self.sourceId)
        }

        /// The item without its class: two registrations of one reference are one item.
        var identity: SyncCoreRefsIdentity {
            return SyncCoreRefsIdentity(kind: self.kind, keyPeer: self.keyPeer, sourcePeer: self.sourcePeer, sourceNamespace: self.sourceNamespace, sourceId: self.sourceId, target: self.target, targetPeer: self.targetPeer)
        }
    }

    var items: [Item]
}

struct SyncCoreRefsIdentity: Hashable {
    let kind: Int32
    let keyPeer: Int64
    let sourcePeer: Int64
    let sourceNamespace: Int32
    let sourceId: Int32
    let target: Int64
    let targetPeer: Int64
}

/// A key as the host knows it: a chat and a kind.
struct SyncCoreRefsSlot: Hashable {
    let peer: Int64
    let kind: Int32

    init(peer: Int64, kind: Int32) {
        self.peer = peer
        self.kind = kind
    }

    init(_ key: SyncCoreRefsKey) {
        self.peer = Int64(bitPattern: key.peer)
        self.kind = Int32(key.kind.syncCoreRefsIndex)
    }

    var key: SyncCoreRefsKey {
        return SyncCoreRefsKey(peer: UInt64(bitPattern: self.peer), kind: SyncCoreRefsKind(syncCoreRefsIndex: Int(self.kind)))
    }
}

extension SyncCoreRefsKind {
    var syncCoreRefsIndex: Int {
        switch self {
        case .reply:
            return 0
        case .message:
            return 1
        case .story:
            return 2
        case .topic:
            return 3
        case .emoji:
            return 4
        }
    }

    init(syncCoreRefsIndex: Int) {
        switch syncCoreRefsIndex {
        case 0:
            self = .reply
        case 1:
            self = .message
        case 2:
            self = .story
        case 3:
            self = .topic
        default:
            self = .emoji
        }
    }
}

let syncCoreRefsTopicKind: Int32 = 3

/// An item as the host feeds it: a persisted reference, or a pending topic (`pendingForumThreadInfos`: its forum is the
/// key's chat, its thread the target, always visible: a chat-list row's topic line).
struct SyncCoreRefsWork: Hashable {
    let identity: SyncCoreRefsIdentity
    let visible: Bool
    let source: MessageId?
}

func syncCoreUpdatePendingSyncReferences(transaction: Transaction, _ f: ([PendingSyncReferences.Item]) -> [PendingSyncReferences.Item]) {
    transaction.updatePreferencesEntry(key: PreferencesKeys.pendingSyncReferences, { entry in
        let current = entry?.get(PendingSyncReferences.self)?.items ?? []
        let updated = f(current)
        if updated == current {
            return entry
        }
        return PreferencesEntry(PendingSyncReferences(items: updated))
    })
}

/// The skeletons of the sources waiting for a reference (`PendingMessageReferences`, which the bubbles read), one
/// registration per source, released when its items settle. Thread-safe: commits register in their own transactions.
final class SyncCoreRefsSkeletons {
    private let registrations = Atomic<[MessageId: PendingMessageReferences.Registration]>(value: [:])
    private let references = Atomic<PendingMessageReferences?>(value: nil)

    func setReferences(_ references: PendingMessageReferences?) {
        let _ = self.references.swap(references)
    }

    func register(_ sourceIds: Set<MessageId>) {
        guard let references = self.references.with({ $0 }) else {
            return
        }
        let new = self.registrations.with { current in sourceIds.filter { current[$0] == nil } }
        for id in new {
            if let registration = references.register(sourceIds: [id]) {
                let _ = self.registrations.modify { current in
                    var current = current
                    if current[id] == nil {
                        current[id] = registration
                    } else {
                        references.release(registration)
                    }
                    return current
                }
            }
        }
    }

    func release(_ sourceIds: Set<MessageId>) {
        guard let references = self.references.with({ $0 }) else {
            return
        }
        var released: [PendingMessageReferences.Registration] = []
        let _ = self.registrations.modify { current in
            var current = current
            for id in sourceIds {
                if let registration = current.removeValue(forKey: id) {
                    released.append(registration)
                }
            }
            return current
        }
        for registration in released {
            references.release(registration)
        }
    }
}

/// The messages a final state stores: its message operations' (`messagesFromOperations`) and the top messages of the
/// channels' reset topic lists (`resetForumTopicLists`), which the replay stores too (`applyLoadMessageHistoryThreadsResults`).
/// What the core registers follow-ups for: the reset topics' were left out, so a story such a message shows, no longer
/// live, was never asked (the truth server's stories wait, 2026-11-06).
func syncCoreStoredMessages(state: AccountMutableState) -> [StoreMessage] {
    var messages = messagesFromOperations(state: state)
    for (_, topics) in state.resetForumTopicLists.sorted(by: { $0.key < $1.key }) {
        if case let .result(result) = topics {
            messages.append(contentsOf: result.messages)
        }
    }
    return messages
}

/// Registers what `messages`, just stored in this transaction, reference and the store lacks: a persisted item per
/// reference (A4), and a skeleton for each source whose reply target or story is missing. `openPeers`: the chats on
/// screen; a first page chat's top message is on screen too (A5).
func syncCoreRegisterReferences(transaction: Transaction, messages: [StoreMessage], openPeers: Set<PeerId>, skeletons: SyncCoreRefsSkeletons?) {
    var items: [PendingSyncReferences.Item] = []
    var skeletonSources = Set<MessageId>()
    var firstPage: Set<PeerId>?
    var candidateTargets = Set<MessageId>()
    var candidateEmoji = Set<Int64>()
    var perMessage: [(MessageId, [MessageId], [MessageId], [StoryId], [Int64])] = []
    var seen = Set<MessageId>()
    for message in messages {
        guard case let .Id(id) = message.id, id.namespace == Namespaces.Message.Cloud, !seen.contains(id) else {
            continue
        }
        seen.insert(id)
        if transaction.getMessage(id) == nil {
            continue
        }
        let peerIsForum = transaction.getPeer(id.peerId)?.isForumOrMonoForum ?? false
        var replies: [MessageId] = []
        var general: [MessageId] = []
        var stories: [StoryId] = []
        for attribute in message.attributes {
            if let attribute = attribute as? ReplyMessageAttribute {
                if attribute.messageId.namespace == Namespaces.Message.Cloud {
                    replies.append(contentsOf: pendingReplyTargets(replyTargets: [attribute.messageId], messageThreadId: message.threadId, peerIsForum: peerIsForum))
                }
            } else {
                general.append(contentsOf: attribute.associatedMessageIds.filter { $0.namespace == Namespaces.Message.Cloud })
            }
            stories.append(contentsOf: attribute.associatedStoryIds)
        }
        for media in message.media {
            stories.append(contentsOf: media.storyIds)
        }
        var fileIds = Set<Int64>()
        extractEmojiFileIds(message: message, fileIds: &fileIds)
        candidateTargets.formUnion(replies)
        candidateTargets.formUnion(general)
        candidateEmoji.formUnion(fileIds)
        if !replies.isEmpty || !general.isEmpty || !stories.isEmpty || !fileIds.isEmpty {
            perMessage.append((id, replies, general, stories, Array(fileIds)))
        }
    }
    if perMessage.isEmpty {
        return
    }
    let storedTargets = transaction.filterStoredMessageIds(candidateTargets)
    let unknownEmoji = candidateEmoji.isEmpty ? Set() : transaction.filterStoredMediaIds(namespace: Namespaces.Media.CloudFile, ids: candidateEmoji)
    for (id, replies, general, stories, fileIds) in perMessage {
        var visible = openPeers.contains(id.peerId)
        if !visible {
            if firstPage == nil {
                firstPage = Set(transaction.getTopChatListEntries(groupId: .root, count: 20).map(\.peerId))
            }
            if let firstPage, firstPage.contains(id.peerId), transaction.getTopPeerMessageId(peerId: id.peerId, namespace: Namespaces.Message.Cloud) == id {
                visible = true
            }
        }
        func item(_ kind: Int32, keyPeer: PeerId?, target: Int64, targetPeer: PeerId?) -> PendingSyncReferences.Item {
            return PendingSyncReferences.Item(kind: kind, keyPeer: keyPeer?.toInt64() ?? 0, sourcePeer: id.peerId.toInt64(), sourceNamespace: id.namespace, sourceId: id.id, target: target, targetPeer: targetPeer?.toInt64() ?? 0, visible: visible)
        }
        for target in replies where !storedTargets.contains(target) {
            items.append(item(0, keyPeer: id.peerId, target: Int64(target.id), targetPeer: target.peerId))
            skeletonSources.insert(id)
        }
        for target in general where !storedTargets.contains(target) {
            items.append(item(1, keyPeer: target.peerId, target: Int64(target.id), targetPeer: target.peerId))
        }
        for story in stories where story.id > 0 {
            if case .item? = transaction.getStory(id: story)?.get(Stories.StoredItem.self) {
                continue
            }
            if transaction.getStory(id: story) != nil {
                // Known expired (an empty entry): nothing to fetch.
                continue
            }
            items.append(item(2, keyPeer: story.peerId, target: Int64(story.id), targetPeer: story.peerId))
            skeletonSources.insert(id)
        }
        for fileId in fileIds where unknownEmoji.contains(fileId) {
            items.append(item(4, keyPeer: nil, target: fileId, targetPeer: nil))
        }
    }
    if items.isEmpty {
        return
    }
    Logger.shared.log("State", "SyncCoreHost: follow-ups registered: \(items.map { "\($0.kind):\($0.sourcePeer)/\($0.sourceId)->\($0.targetPeer)/\($0.target)\($0.visible ? " visible" : "")" })")
    syncCoreUpdatePendingSyncReferences(transaction: transaction, { current in
        var result = current
        var index: [SyncCoreRefsIdentity: Int] = [:]
        for (i, item) in result.enumerated() {
            index[item.identity] = i
        }
        for item in items {
            if let i = index[item.identity] {
                if item.visible && !result[i].visible {
                    result[i].visible = true
                }
            } else {
                index[item.identity] = result.count
                result.append(item)
            }
        }
        return result
    })
    skeletons?.register(skeletonSources)
}

/// What a follow-up's answer carried, by kind, and when its requests went out.
final class SyncCoreRefsAnswerBox {
    enum Content {
        case messages([(Api.Message, Bool)], topics: [(PeerId, Api.ForumTopic)], chats: [Api.Chat], users: [Api.User])
        /// The stories' answer, with the lease that orders it among every request for them (`StoryResolutionLease`).
        case stories(PeerId, ids: [Int32], Api.stories.Stories?, StoryResolutionLease)
        case emoji([Api.Document])
        case topics([(Peer, FetchedForumThreads)])
        case nothing
    }

    let content: Content
    let sentAt: Double

    init(content: Content, sentAt: Double) {
        self.content = content
        self.sentAt = sentAt
    }
}

/// A peer the store cannot name now (not stored, or without an access hash): asked again after the backoff, as the pending
/// topics' retry keeps one (the peer may come back nameable); nothing is sent meanwhile.
private let syncCoreRefsPeerNotStored = SyncCoreRequestError.transient

private func syncCoreRefsRequest<T>(_ request: Signal<T, MTRpcError>) -> Signal<T, SyncCoreRequestError> {
    return request
    |> mapError { error -> SyncCoreRequestError in
        return syncCoreHistoryFailure(error)
    }
}

private func syncCoreRefsMessages(_ result: Api.messages.Messages) -> ([Api.Message], [Api.ForumTopic], [Api.Chat], [Api.User]) {
    switch result {
    case let .messages(data):
        return (data.messages, data.topics, data.chats, data.users)
    case let .messagesSlice(data):
        return (data.messages, data.topics, data.chats, data.users)
    case let .channelMessages(data):
        return (data.messages, data.topics, data.chats, data.users)
    case .messagesNotModified:
        return ([], [], [], [])
    }
}

extension AccountStateManager.Impl {
    /// `send`: the key's request for every item registered up to the want's generation, sent once (the machine
    /// retries).
    func syncCoreRefsSend(_ host: any SyncCoreHosting, token: SyncCoreToken, slot: SyncCoreRefsSlot, items: [SyncCoreRefsWork]) {
        let queue = self.queue
        let postbox = self.postbox
        let network = self.network
        let accountPeerId = self.accountPeerId
        let sentAt = FetchedAnswerAge.now()
        let peerId = PeerId(slot.peer)
        let signal: Signal<SyncCoreRefsAnswer, NoError> = postbox.transaction { transaction -> Signal<SyncCoreRefsAnswerBox.Content, SyncCoreRequestError> in
            switch slot.kind {
            case 0, 1:
                guard let peer = transaction.getPeer(peerId) else {
                    return .fail(syncCoreRefsPeerNotStored)
                }
                let ids: [Api.InputMessage]
                if slot.kind == 0 {
                    ids = Array(Set(items.compactMap { $0.source?.id })).sorted().map { Api.InputMessage.inputMessageReplyTo(.init(id: $0)) }
                } else {
                    ids = Array(Set(items.map { Int32(clamping: $0.identity.target) })).sorted().map { Api.InputMessage.inputMessageID(.init(id: $0)) }
                }
                let request: Signal<Api.messages.Messages, MTRpcError>
                if peerId.namespace == Namespaces.Peer.CloudChannel {
                    guard let inputChannel = apiInputChannel(peer) else {
                        return .fail(syncCoreRefsPeerNotStored)
                    }
                    request = network.request(Api.functions.channels.getMessages(channel: inputChannel, id: ids))
                } else {
                    request = network.request(Api.functions.messages.getMessages(id: ids))
                }
                return syncCoreRefsRequest(request)
                |> map { result -> SyncCoreRefsAnswerBox.Content in
                    let (messages, topics, chats, users) = syncCoreRefsMessages(result)
                    return .messages(messages.map { ($0, false) }, topics: topics.map { (peerId, $0) }, chats: chats, users: users)
                }
            case 2:
                guard let inputPeer = transaction.getPeer(peerId).flatMap(apiInputPeer) else {
                    return .fail(syncCoreRefsPeerNotStored)
                }
                let ids = Array(Set(items.map { Int32(clamping: $0.identity.target) })).sorted()
                // The stories' lease, as the old path's resolver takes one (the truth server's stories, core seed 13;
                // owner, 2026-11-05: "Newest request wins (Recommended)"): the request is ordered among every request for
                // the stories when it is sent, and its answer is written only if no newer one, nor any other writer, came
                // between.
                var snapshots: [Int32: StoryRefreshSnapshot] = [:]
                for id in ids {
                    snapshots[id] = StoryRefreshSnapshot(transaction: transaction, peerId: peerId, id: id)
                }
                let lease = StoryResolutionLease(postbox: postbox, peerId: peerId, snapshots: snapshots)
                let request = network.request(Api.functions.stories.getStoriesByID(peer: inputPeer, id: ids))
                |> beforeStarted {
                    lease.context.sent(lease.request)
                }
                return syncCoreRefsRequest(request)
                |> map { result -> SyncCoreRefsAnswerBox.Content in
                    return .stories(peerId, ids: ids, result, lease)
                }
            case syncCoreRefsTopicKind:
                guard let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) else {
                    return .fail(syncCoreRefsPeerNotStored)
                }
                let threadIds = Array(Set(items.map { $0.identity.target })).sorted()
                let request: Signal<FetchedForumThreads, MTRpcError>
                if let channel = peer as? TelegramChannel, channel.flags.contains(.isMonoforum) {
                    let inputThreadPeers = threadIds.compactMap { transaction.getPeer(PeerId($0)).flatMap(apiInputPeer) }
                    request = network.request(Api.functions.messages.getSavedDialogsByID(flags: 1 << 1, parentPeer: inputPeer, ids: inputThreadPeers))
                    |> map { FetchedForumThreads(savedDialogs: $0) }
                } else {
                    request = network.request(Api.functions.messages.getForumTopicsByID(peer: inputPeer, topics: threadIds.map { Int32(clamping: $0) }))
                    |> map { FetchedForumThreads(forumTopics: $0) }
                }
                return syncCoreRefsRequest(request)
                |> map { result -> SyncCoreRefsAnswerBox.Content in
                    return .topics([(peer, result)])
                }
            default:
                let ids = Array(Set(items.map { $0.identity.target })).sorted()
                var parts: [Signal<[Api.Document], SyncCoreRequestError>] = []
                var offset = 0
                while offset < ids.count {
                    let part = Array(ids[offset ..< min(ids.count, offset + 100)])
                    parts.append(syncCoreRefsRequest(network.request(Api.functions.messages.getCustomEmojiDocuments(documentId: part))))
                    offset += 100
                }
                if parts.isEmpty {
                    return .single(.nothing)
                }
                return combineLatest(parts)
                |> map { results -> SyncCoreRefsAnswerBox.Content in
                    return .emoji(results.flatMap { $0 })
                }
            }
        }
        |> castError(SyncCoreRequestError.self)
        |> switchToLatest
        |> take(1)
        |> map { content -> SyncCoreRefsAnswer in
            return .resolved(content: SyncCoreRefsAnswerBox(content: content, sentAt: sentAt))
        }
        |> `catch` { error -> Signal<SyncCoreRefsAnswer, NoError> in
            return .single(.failed(error: error))
        }
        let _ = accountPeerId
        host.refsInFlight(token).set(signal.start(next: { [weak host] answer in
            queue.async {
                host?.feedRefs(.answered(token: token, answer: answer))
            }
        }))
    }

    /// `commit`: one transaction. An answer older than the record of recent deletions keeps one writes nothing
    /// (`tooOld`); otherwise each found target is written where the store holds none and the app did not delete it
    /// lately, the settled items leave their persisted entry, their skeletons are released and their sources redrawn. A
    /// definite answer settles the items with nothing written (definitely missing), logged.
    func syncCoreRefsCommit(_ host: any SyncCoreHosting, token: SyncCoreToken, plan: SyncCoreRefsPlan, settled: [SyncCoreRefsWork]) {
        let queue = self.queue
        let accountPeerId = self.accountPeerId
        let skeletons = host.refsSkeletons
        let box: SyncCoreRefsAnswerBox?
        let slot: SyncCoreRefsSlot
        switch plan {
        case let .resolved(key, _, content):
            slot = SyncCoreRefsSlot(key)
            box = content as? SyncCoreRefsAnswerBox
            if box == nil {
                assertionFailure("a follow-up answer that is not a SyncCoreRefsAnswerBox")
            }
        case let .rejected(key, gen, error):
            slot = SyncCoreRefsSlot(key)
            box = nil
            Logger.shared.log("State", "SyncCoreHost: follow-ups \(slot) up to \(gen): a definite answer (\(error)); \(settled.count) references definitely missing")
        }
        let signal = self.postbox.transaction { transaction -> SyncCoreRefsCommitResult in
            if let box {
                if FetchedAnswerAge.isTooOldToStore(answeredAt: box.sentAt) {
                    Logger.shared.log("State", "SyncCoreHost: follow-ups \(slot): the answer is older than the record of recent deletions keeps one; writing nothing, asked again")
                    return .tooOld
                }
                // One level (owner, 2026-11-03: "One level (Recommended)"), as the old path does: what a stored target
                // references in turn is not registered, so no reply chain is walked one round trip a link. A target
                // shown later in its chat registers its references through that chat's history fill.
                syncCoreRefsWrite(transaction: transaction, accountPeerId: accountPeerId, content: box.content, sentAt: box.sentAt)
            }
            syncCoreRefsSettle(transaction: transaction, slot: slot, settled: settled, skeletons: skeletons)
            Logger.shared.log("State", "SyncCoreHost: follow-ups \(slot) settled \(settled.count)")
            return .applied
        }
        host.refsInFlight(token).set(signal.start(next: { [weak host] result in
            queue.async {
                host?.feedRefs(.committed(token: token, result: result))
            }
        }))
    }
}

/// The answer's writes, absent-only and through the record of recent deletions and edits.
@discardableResult
private func syncCoreRefsWrite(transaction: Transaction, accountPeerId: PeerId, content: SyncCoreRefsAnswerBox.Content, sentAt: Double) -> [StoreMessage] {
    switch content {
    case let .messages(apiMessages, topics, chats, users):
        let peers = AccumulatedPeers(transaction: transaction, chats: chats, users: users)
        updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: peers)
        var storeMessages: [StoreMessage] = []
        for (apiMessage, _) in apiMessages {
            var peerIsForum = false
            if let peerId = apiMessage.peerId {
                peerIsForum = (transaction.getPeer(peerId) ?? peers.get(peerId))?.isForumOrMonoForum ?? false
            }
            if let message = StoreMessage(apiMessage: apiMessage, accountPeerId: accountPeerId, peerIsForum: peerIsForum) {
                storeMessages.append(message)
            }
        }
        // A target of a topic the store does not know is stored with its topic's info, which the answer carries.
        for (peerId, topic) in topics {
            if case let .forumTopic(data) = topic, transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: Int64(data.id)) == nil {
                storeFetchedForumTopic(transaction: transaction, peerId: peerId, topic: topic, answerPts: nil)
            }
        }
        let notDeleted = fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: storeMessages, logTag: "State", logPrefix: "follow-up")
        let filtered = fetchedMessagesWithRecentEdits(transaction: transaction, messages: notDeleted, since: sentAt, logTag: "State", logPrefix: "follow-up").filter { message in
            if case let .Id(id) = message.id {
                return transaction.getMessage(id) == nil
            }
            return false
        }
        let _ = transaction.addMessages(filtered, location: .Random)
        return filtered
    case let .stories(peerId, ids, result, lease):
        guard let result else {
            return []
        }
        switch result {
        case let .stories(data):
            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: data.chats, users: data.users))
            let parsed = _internal_parseStoriesById(transaction: transaction, peerId: peerId, ids: ids, stories: data.stories)
            // The newest request's answer wins (owner, 2026-11-05: "Newest request wins (Recommended)"): written only
            // where the lease takes it, the story unchanged since the request was sent but by older requests' answers;
            // a newer request's answer or another writer (a push) keeps its copy. Before, anything stored was kept, so
            // a copy from an older answer outlived this newer "missing" (core seed 13).
            var snapshots: [Int32: StoryRefreshSnapshot] = [:]
            for id in ids where parsed.missingIds.contains(id) || parsed.items.contains(where: { $0.id == id }) {
                snapshots[id] = StoryRefreshSnapshot(transaction: transaction, peerId: peerId, id: id)
            }
            let accepted = lease.context.take(snapshots, for: lease.request)
            for id in ids where accepted[id] != nil {
                let storyId = StoryId(peerId: peerId, id: id)
                let updated: CodableEntry
                if let item = parsed.items.first(where: { $0.id == id }), let entry = CodableEntry(item) {
                    updated = entry
                } else if parsed.missingIds.contains(id) {
                    updated = CodableEntry(data: Data())
                    _internal_dropStoryFromActiveList(transaction: transaction, storyId: storyId)
                } else {
                    continue
                }
                if transaction.getStory(id: storyId) != updated {
                    transaction.setStory(id: storyId, value: updated)
                }
                if let previous = snapshots[id] {
                    lease.context.advance(peerId: peerId, id: id, from: previous, to: StoryRefreshSnapshot(transaction: transaction, peerId: peerId, id: id))
                }
            }
        }
        return []
    case let .emoji(documents):
        for document in documents {
            if let file = telegramMediaFileFromApiDocument(document, altDocuments: []) {
                transaction.storeMediaIfNotPresent(media: file)
            }
        }
        return []
    case let .topics(results):
        // Only infos still missing: one stored since (a newer copy) is kept. A topic pending a refresh (a record the
        // account reset kept, whose read may be older than the server's) takes the answer over its record, a local read
        // ahead of it kept (`storeFetchedForumThreads`; `testAnAccountResetRefreshesTheTopicsOfAForumItKeeps`).
        let refreshing = Set((transaction.getPreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos)?.get(PendingForumThreadInfos.self)?.items ?? []).filter(\.refresh).map(\.id))
        var fresh: [(Peer, FetchedForumThreads)?] = []
        for (peer, result) in results {
            let takes = { (threadId: Int64) -> Bool in
                return refreshing.contains(PeerAndBoundThreadId(peerId: peer.id, threadId: threadId)) || transaction.getMessageHistoryThreadInfo(peerId: peer.id, threadId: threadId) == nil
            }
            let items = result.items.filter { item in
                switch item {
                case let .forum(topic):
                    if case let .forumTopic(data) = topic {
                        return takes(Int64(data.id))
                    }
                    return false
                case let .savedDialog(dialog):
                    if case let .monoForumDialog(data) = dialog {
                        return takes(data.peer.peerId.toInt64())
                    }
                    return false
                }
            }
            fresh.append((peer, FetchedForumThreads(items: items, totalCount: result.totalCount, orderByDate: result.orderByDate, pts: result.pts, messages: result.messages, users: result.users, chats: result.chats)))
        }
        storeFetchedForumThreads(transaction: transaction, accountPeerId: accountPeerId, results: fresh)
        return []
    case .nothing:
        return []
    }
}

/// The settled items leave their entry, their skeletons are released and their sources redrawn (found or not).
private func syncCoreRefsSettle(transaction: Transaction, slot: SyncCoreRefsSlot, settled: [SyncCoreRefsWork], skeletons: SyncCoreRefsSkeletons) {
    if slot.kind == syncCoreRefsTopicKind {
        // By thread, whether pending a refresh or not.
        let done = Set(settled.map { PeerAndBoundThreadId(peerId: PeerId(slot.peer), threadId: $0.identity.target) })
        transaction.updatePreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos, { entry in
            let current = entry?.get(PendingForumThreadInfos.self)?.items ?? []
            let updated = current.filter { !done.contains($0.id) }
            if updated == current {
                return entry
            }
            return PreferencesEntry(PendingForumThreadInfos(items: updated))
        })
        return
    }
    let done = Set(settled.map(\.identity))
    var remaining = Set<MessageId>()
    syncCoreUpdatePendingSyncReferences(transaction: transaction, { current in
        let result = current.filter { !done.contains($0.identity) }
        for item in result where item.kind == 0 || item.kind == 2 {
            remaining.insert(item.source)
        }
        return result
    })
    let sources = Set(settled.compactMap(\.source))
    skeletons.release(sources.subtracting(remaining))
    for id in sources {
        transaction.updateMessage(id, update: { current in
            return .update(storeMessageRewritingCurrent(current))
        })
    }
}

/// The persisted items and the pending topics, as the host feeds them.
func syncCoreRefsWork(references: PendingSyncReferences?, topics: PendingForumThreadInfos?) -> [SyncCoreRefsWork] {
    var result: [SyncCoreRefsWork] = []
    for item in references?.items ?? [] {
        result.append(SyncCoreRefsWork(identity: item.identity, visible: item.visible, source: item.source))
    }
    for item in topics?.items ?? [] {
        let identity = SyncCoreRefsIdentity(kind: syncCoreRefsTopicKind, keyPeer: item.peerId, sourcePeer: 0, sourceNamespace: 0, sourceId: 0, target: item.threadId, targetPeer: item.peerId)
        result.append(SyncCoreRefsWork(identity: identity, visible: true, source: nil))
    }
    return result
}

extension AccountStateManager.Impl {
    /// The app's core watches the persisted follow-ups from its first launch: what a commit wrote, what an earlier launch
    /// or the extension left (A4, A6), and the pending topics (A8: on the core path the machine fetches them).
    func syncCoreWatchRefs(_ host: any SyncCoreHosting, disposable: MetaDisposable) {
        let queue = self.queue
        disposable.set((self.postbox.preferencesView(keys: [PreferencesKeys.pendingSyncReferences, PreferencesKeys.pendingForumThreadInfos])
        |> map { view -> [SyncCoreRefsWork] in
            return syncCoreRefsWork(references: view.values[PreferencesKeys.pendingSyncReferences]?.get(PendingSyncReferences.self), topics: view.values[PreferencesKeys.pendingForumThreadInfos]?.get(PendingForumThreadInfos.self))
        }
        |> distinctUntilChanged
        |> deliverOn(queue)).start(next: { [weak host] work in
            host?.refsStoredChanged(work)
        }))
    }
}

extension AccountStateManager.Impl {
    /// The persisted follow-ups read again (the foreground: the extension's leftovers, A6). Sends no request.
    func syncCoreRereadRefs(_ host: any SyncCoreHosting) {
        let queue = self.queue
        let _ = (self.postbox.transaction { transaction -> [SyncCoreRefsWork] in
            return syncCoreRefsWork(references: transaction.getPreferencesEntry(key: PreferencesKeys.pendingSyncReferences)?.get(PendingSyncReferences.self), topics: transaction.getPreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos)?.get(PendingForumThreadInfos.self))
        }).start(next: { [weak host] work in
            queue.async {
                host?.refsStoredChanged(work)
            }
        })
    }
}
