import Foundation

import SwiftSignalKit

public protocol PostboxTypes {
    associatedtype Media
}

public protocol PeerChatState: PostboxCoding {
    func equals(_ other: PeerChatState) -> Bool
}

public enum PostboxUpdateMessage {
    case update(StoreMessage)
    case skip
}

public protocol StoreOrUpdateMessageAction: AnyObject {
    func addOrUpdate(messages: [StoreMessage], transaction: Transaction)
}

/// Tests only: the Postbox behind a transaction (`ProvedIndexTrustedRowsTests` reads its tables as the proved index's
/// model store). `postbox` is private to this file.
extension Transaction {
    var postboxImpl: PostboxImpl? {
        return self.postbox
    }
}

public final class Transaction {
    private let queue: Queue
    private weak var postbox: PostboxImpl?
    var disposed = false
    
    fileprivate init(queue: Queue, postbox: PostboxImpl) {
        assert(queue.isCurrent())

        self.queue = queue
        self.postbox = postbox
    }

    /// Runs `f` on the Postbox queue once this transaction has committed, after everything it wrote can be read
    /// by the next transaction and before its own result is delivered. For work that must not be seen before the
    /// writes it reports (TelegramCore: the deletion events of a stored-message confirmation). Actions run in the
    /// order they were added. `f` must stay short: it must not wait for this Postbox, nor start a transaction of it
    /// synchronously (hand such work to another queue, as a dispatch does). There is no rollback to skip them on:
    /// `internalTransaction` has no rollback branch, and the actions run once `valueBox.commit()` has returned.
    public func afterCommit(_ f: @escaping () -> Void) {
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        self.postbox?.addAfterCommitAction(f)
    }
    
    public func keychainEntryForKey(_ key: String) -> Data? {
        assert(self.queue.isCurrent())

        assert(!self.disposed)
        return self.postbox?.keychainTable.get(key)
    }
    
    public func setKeychainEntry(_ value: Data, forKey key: String) {
        assert(!self.disposed)
        self.postbox?.keychainTable.set(key, value: value)
    }
    
    public func addMessages(_ messages: [StoreMessage], location: AddMessagesLocation) -> [Int64: MessageId] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.addMessages(transaction: self, messages: messages, location: location)
        } else {
            return [:]
        }
    }
    
    public func messageExists(id: MessageId) -> Bool {
        if let postbox = self.postbox {
            return postbox.messageHistoryIndexTable.exists(id)
        } else {
            return false
        }
    }
    
    public func countIncomingMessage(id: MessageId) {
        assert(!self.disposed)
        if let postbox = self.postbox {
            postbox.countIncomingMessage(id: id)
        }
    }
    
    public func addHole(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, range: ClosedRange<MessageId.Id>) {
        assert(!self.disposed)
        self.postbox?.addHole(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: range)
    }
    
    /// The interim close (the proved-store design's `closeRange`, §4.5): `range` of `space` is known complete and leaves its
    /// holes (a main history's close in every space of the chat, a thread's in its own space and its seeded tag spaces).
    /// It claims what it closes, so its callers are listed (`submodules/Postbox/ClaimCallers.txt`): today L2's three
    /// closes (a fill's, the reset's clearing above its top, the reply-thread opener's), until C4b makes them proved
    /// writes. There is no free `removeHole`: every other claim is a named move.
    public func closeHistoryRange(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, range: ClosedRange<MessageId.Id>) {
        assert(!self.disposed)
        self.postbox?.removeHole(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: range)
    }

    /// A history's start (Task 6 of the C4a.2 plan), under one of the three history-start laws: the server holds no message
    /// of the space below `id`. A topic's (`threadId`) starts at its creation message, a chat's at its creation or
    /// migration message, and a topic this client created is empty when its creation is answered (`id` `Int32.max`).
    /// `[1, id − 1]` goes out of the topic's holes (its own space and its seeded tag spaces), or out of every space's of
    /// the chat but a custom tag's (`clearHistoryToTop`'s removal). Nothing for `id` 1.
    public func markHistoryStart(peerId: PeerId, namespace: MessageId.Namespace, threadId: Int64?, id: MessageId.Id) {
        assert(!self.disposed)
        self.postbox?.markHistoryStart(peerId: peerId, namespace: namespace, threadId: threadId, id: id)
    }

    /// The account's own sent message that took its Cloud id `id` in place (P2 of the C4a.2 plan): `updateMessage` gave
    /// its sending copy the id, which moves no anchor and holes nothing. Sequenced (the chat's state had reached the pts
    /// before the send, so every server message below the id is stored or under a hole), nothing more is written but the
    /// derived anchor's raise, as after every store; not sequenced (an answer without the send's pts, which no send's
    /// answer is today), the message is stored out of order: R2's hole below it in every space it lies in, as
    /// `.Random`'s. Only for an id the chat did not hold before the copy took it: a copy merged into the message the
    /// difference brought writes nothing. Nothing for a chat the seed does not anchor.
    public func storeSentMessageInPlace(_ id: MessageId, sequenced: Bool) {
        assert(!self.disposed)
        self.postbox?.storeSentMessageInPlace(transaction: self, id: id, sequenced: sequenced)
    }

    /// A range the client does not know (the no-hidden-gap design's R1: a too-long answer's, a reset's, a new anchor's):
    /// holed in the main history, every tag space and every thread of the chat with a message stored.
    public func addHoleInEverySpace(peerId: PeerId, namespace: MessageId.Namespace, range: ClosedRange<MessageId.Id>) {
        assert(!self.disposed)
        self.postbox?.addHoleInEverySpace(peerId: peerId, namespace: namespace, range: range)
    }
    
    /// The hole of each space that contains `id` (`range.contains(id.id)`), a hole that starts or ends exactly
    /// at `id` included; a space with no such hole is absent. The hole index's own `containing(id:)` answers,
    /// per space, the first hole whose upper bound is strictly above the id it is given (its range query
    /// excludes its start key, and it does not check the lower bound), so it is asked from `id - 1`, which
    /// admits a hole ending exactly at `id`, and its answer is filtered to the holes that contain `id`. Its
    /// other callers (read-state bookkeeping) and `getThreadIndexHole` keep the unfiltered answer. `Int32.min`
    /// is not the only edge: the keys store the id big-endian in two's complement, so every start id below 0
    /// (asked for any id <= 0) sorts after every positive key and the answer is `[:]`, which is correct, since no
    /// hole holds an id <= 0.
    public func getHole(containing id: MessageId) -> [MessageHistoryHoleSpace: ClosedRange<MessageId.Id>] {
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        let startId = id.id > Int32.min ? id.id - 1 : id.id
        guard let holes = self.postbox?.messageHistoryHoleIndexTable.containing(id: MessageId(peerId: id.peerId, namespace: id.namespace, id: startId)) else {
            return [:]
        }
        return holes.filter { $0.value.contains(id.id) }
    }
    
    public func getHoles(peerId: PeerId, namespace: MessageId.Namespace) -> IndexSet {
        assert(!self.disposed)
        return self.postbox?.messageHistoryHoleIndexTable.closest(peerId: peerId, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1)) ?? IndexSet()
    }
    
    public func getThreadIndexHoles(peerId: PeerId, threadId: Int64, namespace: MessageId.Namespace) -> IndexSet {
        assert(!self.disposed)
        return self.postbox!.messageHistoryThreadHoleIndexTable.closest(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
    }

    /// The ids of `range` under a hole of one space (the main history, a tag, a thread, a thread's tag).
    public func getHoles(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, space: MessageHistoryHoleSpace, in range: ClosedRange<MessageId.Id>) -> IndexSet {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return IndexSet()
        }
        let holes: IndexSet
        if let threadId {
            holes = postbox.messageHistoryThreadHoleIndexTable.closest(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: range)
        } else {
            holes = postbox.messageHistoryHoleIndexTable.closest(peerId: peerId, namespace: namespace, space: space, range: range)
        }
        return holes.intersection(IndexSet(integersIn: Int(range.lowerBound) ... Int(range.upperBound)))
    }

    /// Whether a thread's tag space (a forum topic's media tab, its pinned bar) is seeded: it has rows only once a view or
    /// a fill of it read it, and is one hole over every id until then (lazy seeding, D18 of the proved-store design).
    /// Seeds nothing, unlike `getHoles`.
    public func isThreadTagHoleSpaceSeeded(peerId: PeerId, threadId: Int64, tag: MessageTags) -> Bool {
        assert(!self.disposed)
        return self.postbox?.messageHistoryMetadataTable.threadTagHoleIndexSeededTags(peerId: peerId, threadId: threadId).contains(tag) ?? false
    }

    /// The ids of `range` under a hole of custom tag `tag`'s space (Saved Messages' reaction tags; with `regularTag`, its
    /// space of that tag), in thread `threadId` or the whole chat. A read of the space: it seeds an uninitialized one.
    public func getCustomTagHoles(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, tag: MemoryBuffer, regularTag: MessageTags?, in range: ClosedRange<MessageId.Id>) -> IndexSet {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return IndexSet()
        }
        let holes: IndexSet
        if let regularTag {
            holes = postbox.messageCustomTagWithTagHoleIndexTable.closest(peerId: peerId, threadId: threadId, tag: tag, regularTag: regularTag.rawValue, namespace: namespace, range: range)
        } else {
            holes = postbox.messageCustomTagHoleIndexTable.closest(peerId: peerId, threadId: threadId, tag: tag, namespace: namespace, range: range)
        }
        return holes.intersection(IndexSet(integersIn: Int(range.lowerBound) ... Int(range.upperBound)))
    }

    /// Whether custom tag `tag`'s space (with `regularTag`, its space of that tag) in thread `threadId` or the whole chat is
    /// initialized: one hole over every id once, then written down. Seeds nothing, unlike `getCustomTagHoles`.
    public func isCustomTagHoleSpaceInitialized(peerId: PeerId, threadId: Int64?, tag: MemoryBuffer, regularTag: MessageTags?) -> Bool {
        assert(!self.disposed)
        guard let postbox = self.postbox, let id = postbox.messageCustomTagIdTable.existingId(tag: tag) else {
            return false
        }
        if let regularTag {
            return postbox.messageHistoryMetadataTable.isPeerCustomTagInitialized(peerId: peerId, threadId: threadId, tag: id, regularTag: regularTag.rawValue)
        }
        return postbox.messageHistoryMetadataTable.isPeerCustomTagInitialized(peerId: peerId, threadId: threadId, tag: id)
    }

    /// Whether a thread's hole index is initialized (one hole over every id once, then written down): a read of its holes
    /// initializes it, this does not. For tests that compare what two stores touched.
    func isThreadHoleIndexInitialized(peerId: PeerId, threadId: Int64) -> Bool {
        assert(!self.disposed)
        return self.postbox?.messageHistoryMetadataTable.isThreadHoleIndexInitialized(peerId: peerId, threadId: threadId) ?? false
    }

    /// The newest id stored in a history space of `peerId` (the main history, a thread's own, a tag's, a thread's tag's or
    /// a custom tag's, with or without a tag), by id, where it is above `floor`; where it is not, an id at most `floor`, so
    /// the higher of the two is exact. Nil when the space stores nothing. Read by id though every space but the main
    /// history is keyed by date: imported history puts an old date above newer ids (a fill's I-2 measure, Task 8 of the
    /// C4a.2 plan).
    public func getMessageHistorySpaceNewestId(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, floor: MessageId.Id) -> MessageId.Id? {
        assert(!self.disposed)
        return self.postbox?.newestStoredId(peerId: peerId, namespace: namespace, space: space, threadId: threadId, floor: floor)
    }

    /// The number of times this Postbox found, at the start of a transaction, that another process had committed to the
    /// database since its last one (the notification extension, say). What such a commit deleted or edited is not in
    /// this process's records (`RecentlyDeletedMessages`, `RecentlyEditedMessages`).
    public func externalCommitSequence() -> Int64 {
        assert(!self.disposed)
        return self.postbox?.externalCommitSequence ?? 0
    }

    /// The number of hole additions made so far (`holeAdded(peerId:namespace:intersecting:since:)` reads from it).
    public func holeAdditionSequence() -> Int64 {
        assert(!self.disposed)
        return self.postbox?.holeAdditions.sequence ?? 0
    }

    /// Whether a hole was added since `sequence` over any id of `range` of the peer's namespace, in any space or
    /// thread, by any writer, an addition over ids already in a hole included (the hole tables do not change then).
    /// Kept in memory for the last additions only: a `sequence` older than that answers true.
    public func holeAdded(peerId: PeerId, namespace: MessageId.Namespace, intersecting range: ClosedRange<MessageId.Id>, since sequence: Int64) -> Bool {
        assert(!self.disposed)
        return self.postbox?.holeAdditions.added(peerId: peerId, namespace: namespace, intersecting: range, since: sequence) ?? true
    }
    
    /// The first hole of each space of the thread whose upper bound is strictly above `id`: like the hole
    /// index's `containing`, its range query excludes its start key, so a hole ending exactly at `id` is not
    /// returned, and it does not check the lower bound, so a hole wholly above `id` is returned (unlike
    /// `getHole(containing:)`). The thread read paths rely on that (StateReplay's thread read-state update,
    /// InstallInteractiveReadMessagesAction, ReplyThreadHistory): they keep a thread's unread count when its
    /// top message is read while a hole lies above it, since newer messages may be unread there. Pinned by
    /// HoleContainingTests.
    public func getThreadIndexHole(peerId: PeerId, threadId: Int64, namespace: MessageId.Namespace, containing id: MessageId.Id) -> [MessageHistoryHoleSpace: ClosedRange<MessageId.Id>] {
        assert(!self.disposed)
        return self.postbox!.messageHistoryThreadHoleIndexTable.containing(threadId: threadId, id: MessageId(peerId: peerId, namespace: namespace, id: id))
    }

    public func getThreadMessageCount(peerId: PeerId, threadId: Int64, namespace: MessageId.Namespace, fromIdExclusive: Int32?, toIndex: MessageIndex) -> Int? {
        assert(!self.disposed)
        let fromIndex: MessageIndex?
        if let fromIdExclusive = fromIdExclusive {
            if let message = self.postbox?.getMessage(MessageId(peerId: peerId, namespace: namespace, id: fromIdExclusive)) {
                fromIndex = message.index.peerLocalSuccessor()
            } else {
                fromIndex = self.postbox!.messageHistoryIndexTable.closestIndex(id: MessageId(peerId: peerId, namespace: namespace, id: fromIdExclusive))?.peerLocalSuccessor()
            }
        } else {
            fromIndex = nil
        }

        if let fromIndex = fromIndex {
            return self.postbox!.messageHistoryThreadsTable.getMessageCountInRange(threadId: threadId, peerId: peerId, namespace: namespace, lowerBound: fromIndex, upperBound: toIndex)
        } else {
            return nil
        }
    }
    
    public func doesChatListGroupContainHoles(groupId: PeerGroupId) -> Bool {
        assert(!self.disposed)
        return self.postbox?.chatListTable.doesGroupContainHoles(groupId: groupId) ?? false
    }
    
    public func recalculateChatListGroupStats(groupId: PeerGroupId) {
        assert(!self.disposed)
        self.postbox?.recalculateChatListGroupStats(groupId: groupId)
    }
    
    public func replaceChatListHole(groupId: PeerGroupId, index: MessageIndex, hole: ChatListHole?) {
        assert(!self.disposed)
        self.postbox?.replaceChatListHole(groupId: groupId, index: index, hole: hole)
    }
    
    public func allChatListHoles(groupId: PeerGroupId) -> [ChatListHole] {
        assert(!self.disposed)
        return self.postbox?.chatListTable.getHoles(groupId: groupId) ?? []
    }
    
    public func addChatListHole(groupId: PeerGroupId, hole: ChatListHole) {
        assert(!self.disposed)
        self.postbox?.addChatListHole(groupId: groupId, hole: hole)
    }
    
    public func deleteMessages(_ messageIds: [MessageId], forEachMedia: ((Media) -> Void)?) {
        assert(!self.disposed)
        self.postbox?.deleteMessages(messageIds, forEachMedia: forEachMedia)
    }
    
    public func deleteMessagesInRange(peerId: PeerId, namespace: MessageId.Namespace, minId: MessageId.Id, maxId: MessageId.Id, forEachMedia: ((Media) -> Void)?) {
        assert(!self.disposed)
        self.postbox?.deleteMessagesInRange(peerId: peerId, namespace: namespace, minId: minId, maxId: maxId, forEachMedia: forEachMedia)
    }
    
    public func withAllMessages(peerId: PeerId, namespace: MessageId.Namespace? = nil, _ f: (Message) -> Bool) {
        self.postbox?.withAllMessages(peerId: peerId, namespace: namespace, f)
    }
    
    public func clearHistory(_ peerId: PeerId, threadId: Int64?, minTimestamp: Int32?, maxTimestamp: Int32?, namespaces: MessageIdNamespaces, forEachMedia: ((Media) -> Void)?) {
        assert(!self.disposed)
        self.postbox?.clearHistory(transaction: self, peerId, threadId: threadId, minTimestamp: minTimestamp, maxTimestamp: maxTimestamp, namespaces: namespaces, forEachMedia: forEachMedia)
    }

    /// The interactive clear of a whole chat (P3 of the C4a.2 plan), under the `deleteHistory` law: the account's server
    /// history of `peerId` is empty up to `top`, the chat's newest stored message in `namespace`. Its messages there go,
    /// the range `1...top` is recorded as recently deleted (a fill in flight brings back nothing under it), and the anchor
    /// rises to the top. Every other clear is `clearHistory`.
    public func clearHistoryToTop(_ peerId: PeerId, namespace: MessageId.Namespace, top: MessageId.Id, forEachMedia: ((Media) -> Void)?) {
        assert(!self.disposed)
        self.postbox?.clearHistoryToTop(transaction: self, peerId: peerId, namespace: namespace, top: top, forEachMedia: forEachMedia)
    }
    
    public func removeAllMessagesWithAuthor(_ peerId: PeerId, authorId: PeerId, namespace: MessageId.Namespace, forEachMedia: ((Media) -> Void)?) {
        assert(!self.disposed)
        self.postbox?.removeAllMessagesWithAuthor(peerId, authorId: authorId, namespace: namespace, forEachMedia: forEachMedia)
    }
    
    public func removeAllMessagesWithGlobalTag(tag: GlobalMessageTags) {
        assert(!self.disposed)
        self.postbox?.removeAllMessagesWithGlobalTag(tag: tag)
    }
    
    public func removeAllMessagesWithForwardAuthor(_ peerId: PeerId, forwardAuthorId: PeerId, namespace: MessageId.Namespace, forEachMedia: ((Media) -> Void)?) {
        assert(!self.disposed)
        self.postbox?.removeAllMessagesWithForwardAuthor(peerId, forwardAuthorId: forwardAuthorId, namespace: namespace, forEachMedia: forEachMedia)
    }
    
    public func messageIdsForGlobalIds(_ ids: [Int32]) -> [MessageId] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.messageIdsForGlobalIds(ids)
        } else {
            return []
        }
    }
    public func failedMessageIds(for peerId: PeerId) -> [MessageId] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.failedMessageIds(for: peerId)
        } else {
            return []
        }
    }
    
    /// The ids of every message carrying `tag` among its local tags, in all chats.
    public func getMessageIdsWithLocalTag(_ tag: LocalMessageTags) -> [MessageId] {
        assert(!self.disposed)
        return self.postbox?.localMessageHistoryTagsTable.get(tag: tag) ?? []
    }

    // Every outgoing message not yet sent: pending (unsent) or failed, in all chats.
    public func getAllUnsentAndFailedMessageIds() -> [MessageId] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.allUnsentAndFailedMessageIds()
        } else {
            return []
        }
    }
    
    public func deleteMessagesWithGlobalIds(_ ids: [Int32], forEachMedia: ((Media) -> Void)?) {
        assert(!self.disposed)
        if let postbox = self.postbox {
            // Every requested global id, stored or not: a message never stored here maps to no MessageId
            // below, and a fetch in flight may be bringing it back (RecentlyDeletedMessages.swift).
            postbox.messageHistoryTable.recentlyDeletedMessages.add(globalIds: ids)
            let messageIds = postbox.messageIdsForGlobalIds(ids)
            postbox.deleteMessages(messageIds, forEachMedia: forEachMedia)
        }
    }

    /// Whether `id` was deleted from this Postbox in the last few minutes (in memory, per process;
    /// RecentlyDeletedMessages.swift): asked for by id, by global id (where its namespaces have global ids),
    /// inside a deleted id range, or removed by a history clear or an author or tag removal. A fetch that was
    /// in flight meanwhile must not store it again: the server's answer can predate the deletion.
    public func wasMessageDeletedRecently(_ id: MessageId) -> Bool {
        // The record takes no lock: only the Postbox queue reads or writes it.
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        return self.postbox?.messageHistoryTable.wasDeletedRecently(id) ?? false
    }

    /// Records that `peerId`'s chat-list folder changed now, by a local move or by the server's folder update (in
    /// memory, per process; ChatListFolderChanges.swift). A chat-list page requested before (`chatListFolderChangeMark`
    /// read then) writes no folder for it: its answer can predate the change.
    public func noteChatListFolderChange(_ peerId: PeerId) {
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        self.postbox?.chatListFolderChanges.note(peerId)
    }

    /// Records that this process's sync of `groupId`'s pinned chats wrote `itemIds` on the server, its answer in now (in
    /// memory, per process; PinnedItemsServerWrites.swift).
    public func notePinnedItemsServerWrite(groupId: PeerGroupId, itemIds: [PinnedItemId]) {
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        self.postbox?.pinnedItemsServerWrites.note(groupId: groupId, itemIds: itemIds)
    }

    /// The mark of the pinned lists' server writes so far, read when a read of the server's pinned chats goes out.
    public func pinnedItemsServerWriteMark() -> Int64 {
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        return self.postbox?.pinnedItemsServerWrites.mark ?? 0
    }

    /// The list this process's sync last wrote on the server for `groupId`, if that write was answered after `mark`.
    public func pinnedItemsServerWrite(groupId: PeerGroupId, since mark: Int64) -> [PinnedItemId]? {
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        return self.postbox?.pinnedItemsServerWrites.written(groupId: groupId, since: mark)
    }

    /// The mark of the folder changes noted so far: a change noted later is after it (`chatListFolderChanged`).
    public func chatListFolderChangeMark() -> Int64 {
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        return self.postbox?.chatListFolderChanges.mark ?? 0
    }

    /// Whether `peerId`'s folder change was noted after `mark` (`chatListFolderChangeMark`).
    public func chatListFolderChanged(_ peerId: PeerId, since mark: Int64) -> Bool {
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        return self.postbox?.chatListFolderChanges.changed(peerId, since: mark) ?? false
    }

    /// Forgets the deletions recorded for `peerId` (`wasMessageDeletedRecently` answers false for its messages
    /// again; global ids stay). Only for a removal that was local only, whose messages the server still has and
    /// the next fetch must store: a debug reset of a chat's cached history.
    public func forgetRecentlyDeletedMessages(peerId: PeerId) {
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        self.postbox?.messageHistoryTable.recentlyDeletedMessages.forget(peerId: peerId)
    }

    /// Records an edit the update replay received, whether a stored message took it or none was stored (in memory, per
    /// process; RecentlyEditedMessages.swift). `message` is the edited message as the edit carried it. A fetch whose
    /// request went out before it may be bringing the message with its old content, and stores this edit in its place
    /// (`recentMessageEdit`).
    public func recordMessageEdit(_ message: StoreMessage) {
        // The record takes no lock: only the Postbox queue reads or writes it.
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        self.postbox?.recentlyEditedMessages.add(message)
    }

    /// The latest edit of `id` recorded by `recordMessageEdit` in the last few minutes, when it was recorded at or
    /// after `since`, the time the fetch asking for `id` went out, on the system uptime clock; nil otherwise. An edit
    /// recorded before the fetch went out is in its answer. Kept as long as a deletion is
    /// (`recentlyDeletedMessagesLifetime`).
    public func recentMessageEdit(_ id: MessageId, since: Double) -> StoreMessage? {
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        return self.postbox?.recentlyEditedMessages.edit(of: id, since: since)
    }

    /// Records `value` as part `part` of message `id`, stored or not, after an update that changed that part alone (a
    /// reaction update's reactions), in memory, per process (RecentlyEditedMessages.swift). A fetch whose request went
    /// out before it may be bringing the message with the part's older value, and stores this one in its place
    /// (`recentMessagePart`). The caller chooses the part numbers and what it keeps; a later `recordMessageEdit` of the
    /// message supersedes every part recorded before it.
    public func recordMessagePart(_ value: Any, part: Int32, of id: MessageId) {
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        self.postbox?.recentlyEditedMessages.addPart(value, part: part, of: id)
    }

    /// Part `part` of `id` recorded by `recordMessagePart` at or after `since`, as `recentMessageEdit`.
    public func recentMessagePart(_ part: Int32, of id: MessageId, since: Double) -> Any? {
        assert(self.queue.isCurrent())
        assert(!self.disposed)
        return self.postbox?.recentlyEditedMessages.part(part, of: id, since: since)
    }

    /// How long `wasMessageDeletedRecently` remembers a deletion, in seconds (5 minutes, on the system uptime
    /// clock). An answer older than this when it is stored can predate a deletion the record has already
    /// forgotten, so TelegramCore fetches again rather than store one (`FetchedAnswerAge`).
    public static let recentlyDeletedMessagesLifetime: Double = RecentlyDeletedMessages.defaultLifetime
    
    public func messageIdForGloballyUniqueMessageId(peerId: PeerId, id: Int64) -> MessageId? {
        assert(!self.disposed)
        return self.postbox?.messageIdForGloballyUniqueMessageId(peerId: peerId, id: id)
    }
    
    public func resetIncomingReadStates(_ states: [PeerId: [MessageId.Namespace: PeerReadState]]) {
        assert(!self.disposed)
        self.postbox?.resetIncomingReadStates(states)
    }
    
    public func setNeedsIncomingReadStateSynchronization(_ peerId: PeerId) {
        assert(!self.disposed)
        self.postbox?.setNeedsIncomingReadStateSynchronization(peerId)
    }
    
    public func confirmSynchronizedIncomingReadState(_ peerId: PeerId) {
        assert(!self.disposed)
        self.postbox?.confirmSynchronizedIncomingReadState(peerId)
    }
    
    /// The peer's queued read-state synchronization operation, this transaction's changes included.
    public func getIncomingReadStateSynchronizationOperation(_ peerId: PeerId) -> PeerReadStateSynchronizationOperation? {
        assert(!self.disposed)
        return self.postbox?.getIncomingReadStateSynchronizationOperation(peerId)
    }
    
    /// Queues a push of the peer's incoming read state (validated after when `thenSync`), replacing what is queued.
    public func setNeedsIncomingReadStatePush(_ peerId: PeerId, thenSync: Bool) {
        assert(!self.disposed)
        self.postbox?.setNeedsIncomingReadStatePush(peerId, thenSync: thenSync)
    }
    
    public func applyIncomingReadMaxId(_ messageId: MessageId) {
        assert(!self.disposed)
        self.postbox?.applyIncomingReadMaxId(messageId)
    }
    
    public func applyOutgoingReadMaxId(_ messageId: MessageId) {
        assert(!self.disposed)
        self.postbox?.applyOutgoingReadMaxId(messageId)
    }
    
    public func applyInteractiveReadMaxIndex(_ messageIndex: MessageIndex) -> [MessageId] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.applyInteractiveReadMaxIndex(messageIndex: messageIndex)
        } else {
            return []
        }
    }
    
    public func applyMarkUnread(peerId: PeerId, namespace: MessageId.Namespace, value: Bool, interactive: Bool) {
        assert(!self.disposed)
        self.postbox?.applyMarkUnread(peerId: peerId, namespace: namespace, value: value, interactive: interactive)
    }
    
    public func applyOutgoingReadMaxIndex(_ messageIndex: MessageIndex) -> [MessageId] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.applyOutgoingReadMaxIndex(messageIndex)
        } else {
            return []
        }
    }
    
    public func resetPeerGroupSummary(groupId: PeerGroupId, namespace: MessageId.Namespace, summary: PeerGroupUnreadCountersSummary) {
        assert(!self.disposed)
        self.postbox?.resetPeerGroupSummary(groupId: groupId, namespace: namespace, summary: summary)
    }
    
    public func setNeedsPeerGroupMessageStatsSynchronization(groupId: PeerGroupId, namespace: MessageId.Namespace) {
        assert(!self.disposed)
        self.postbox?.setNeedsPeerGroupMessageStatsSynchronization(groupId: groupId, namespace: namespace)
    }
    
    public func confirmSynchronizedPeerGroupMessageStats(groupId: PeerGroupId, namespace: MessageId.Namespace) {
        assert(!self.disposed)
        self.postbox?.confirmSynchronizedPeerGroupMessageStats(groupId: groupId, namespace: namespace)
    }
    
    public func getState() -> PostboxCoding? {
        assert(!self.disposed)
        return self.postbox?.getState()
    }
    
    public func setState(_ state: PostboxCoding) {
        assert(!self.disposed)
        self.postbox?.setState(state)
    }
    
    public func getPeerChatState(_ id: PeerId) -> PeerChatState? {
        assert(!self.disposed)
        return self.postbox?.peerChatStateTable.get(id)?.getLegacy() as? PeerChatState
    }
    
    public func setPeerChatState(_ id: PeerId, state: PeerChatState) {
        assert(!self.disposed)
        self.postbox?.setPeerChatState(id, state: state)
    }
    
    public func getGlobalNotificationSettings() -> PostboxGlobalNotificationSettings {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.getGlobalNotificationSettings(transaction: self)
        } else {
            preconditionFailure()
        }
    }
    
    public func getPeerChatInterfaceState(_ id: PeerId) -> StoredPeerChatInterfaceState? {
        assert(!self.disposed)
        return self.postbox?.peerChatInterfaceStateTable.get(id)
    }

    public func getPeerChatThreadInterfaceState(_ id: PeerId, threadId: Int64) -> StoredPeerChatInterfaceState? {
        assert(!self.disposed)
        return self.postbox?.peerChatThreadInterfaceStateTable.get(PeerChatThreadId(peerId: id, threadId: threadId))
    }
    
    public func setPeerChatInterfaceState(_ id: PeerId, state: StoredPeerChatInterfaceState?) {
        assert(!self.disposed)
        self.postbox?.setPeerChatInterfaceState(id, state: state)
    }
    
    public func setPeerChatThreadInterfaceState(_ id: PeerId, threadId: Int64, state: StoredPeerChatInterfaceState?) {
        assert(!self.disposed)
        self.postbox?.setPeerChatThreadInterfaceState(id, threadId: threadId, state: state)
    }
    
    public func getPeer(_ id: PeerId) -> Peer? {
        assert(!self.disposed)
        return self.postbox?.peerTable.get(id)
    }
    
    public func getPeerReadStates(_ id: PeerId) -> [(MessageId.Namespace, PeerReadState)]? {
        assert(!self.disposed)
        return self.postbox?.readStateTable.getCombinedState(id)?.states
    }
    
    public func getCombinedPeerReadState(_ id: PeerId) -> CombinedPeerReadState? {
        assert(!self.disposed)
        return self.postbox?.readStateTable.getCombinedState(id)
    }
    
    public func getPeerNotificationSettings(id: PeerId) -> PeerNotificationSettings? {
        assert(!self.disposed)
        return self.postbox?.peerNotificationSettingsTable.getEffective(id)
    }
    
    public func getAllPeerNotificationSettings() -> [PeerId : PeerNotificationSettings]? {
        assert(!self.disposed)
        return self.postbox?.peerNotificationSettingsTable.getAll()
    }
    
    public func getPendingPeerNotificationSettings(_ id: PeerId) -> PeerNotificationSettings? {
        assert(!self.disposed)
        return self.postbox?.peerNotificationSettingsTable.getPending(id)
    }
    
    public func updatePeersInternal(_ peers: [Peer], update: (Peer?, Peer) -> Peer?) {
        assert(!self.disposed)
        self.postbox?.updatePeers(peers, update: update)
    }
    
    public func getPeerChatListInclusion(_ id: PeerId) -> PeerChatListInclusion {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.getPeerChatListInclusion(id)
        }
        return .notIncluded
    }
    
    public func getAssociatedPeerIds(_ id: PeerId) -> Set<PeerId> {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.reverseAssociatedPeerTable.get(peerId: id)
        }
        return []
    }
    
    public func getTopPeerMessageId(peerId: PeerId, namespace: MessageId.Namespace) -> MessageId? {
        assert(!self.disposed)
        return self.getTopPeerMessageIndex(peerId: peerId, namespace: namespace)?.id
    }
    
    public func getTopPeerMessageIndex(peerId: PeerId, namespace: MessageId.Namespace) -> MessageIndex? {
        assert(!self.disposed)
        return self.postbox?.getTopPeerMessageIndex(peerId: peerId, namespace: namespace)
    }
    
    public func getTopPeerMessageIndex(peerId: PeerId) -> MessageIndex? {
        assert(!self.disposed)
        return self.postbox?.getTopPeerMessageIndex(peerId: peerId)
    }

    /// The ids of the messages of `peerId` stored in `namespace` with an id inside `range`, read from the id
    /// index, so in id order (not timestamp order): lowest first, or highest first with `fromUpperBound`. At
    /// most `limit` ids; `limit <= 0`, or a limit above `Int32.max`, returns every one. `range` must not start
    /// below 0: the index orders negative ids after positive ones.
    public func messageIdsInRange(peerId: PeerId, namespace: MessageId.Namespace, range: ClosedRange<MessageId.Id>, limit: Int, fromUpperBound: Bool = false) -> [MessageId] {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return []
        }
        return postbox.messageHistoryIndexTable.messageIdsInRange(peerId: peerId, namespace: namespace, range: range, limit: limit, fromUpperBound: fromUpperBound)
    }

    /// The indices of the messages of `peerId` stored in `namespace` that carry `tag` and have an id inside
    /// `range`, in index order: newest first with `fromUpperBound`, else oldest first. At most `limit`
    /// (`limit <= 0`: all). Unlike `getMessageIndicesWithTag` (the 1000 newest), this reads only the part of the
    /// tag's index between the stored messages just outside `range`, whatever its age.
    ///
    /// The tag's index is ordered by date (then id), so those two neighbours bound the read by date: a message
    /// of `range` dated before the lower neighbour or after the upper one is not returned, whichever side was
    /// imported (an imported message has a new id and an old date). Only crossed neighbours (the lower one
    /// dated after the upper one) make it read the chat's whole index for the tag instead. A caller must treat
    /// an id it did not get as unknown, not as absent. `range` must not start below 0.
    public func messageIndicesWithTag(peerId: PeerId, namespace: MessageId.Namespace, tag: MessageTags, range: ClosedRange<MessageId.Id>, limit: Int, fromUpperBound: Bool = false) -> [MessageIndex] {
        assert(!self.disposed)
        assert(range.lowerBound >= 0)
        guard let postbox = self.postbox else {
            return []
        }
        let lower = postbox.messageHistoryIndexTable.closestIndex(peerId: peerId, namespace: namespace, below: range.lowerBound)
        let upper = postbox.messageHistoryIndexTable.closestIndex(peerId: peerId, namespace: namespace, above: range.upperBound)
        return postbox.messageHistoryTagsTable.indices(tag: tag, peerId: peerId, namespace: namespace, idRange: range, after: lower, before: upper, fromUpper: fromUpperBound, limit: limit)
    }
    
    /// The indices of the messages of `peerId`'s thread `threadId` stored in `namespace`, carrying `tag` when one is
    /// given, with an id inside `range`: `messageIndicesWithTag` over the thread's index (or the thread's index for the
    /// tag), bounded by date in the same way, so an id it did not return is unknown, not absent.
    public func messageIndicesInThread(peerId: PeerId, threadId: Int64, namespace: MessageId.Namespace, tag: MessageTags?, range: ClosedRange<MessageId.Id>, limit: Int, fromUpperBound: Bool = false) -> [MessageIndex] {
        assert(!self.disposed)
        assert(range.lowerBound >= 0)
        guard let postbox = self.postbox else {
            return []
        }
        let lower = postbox.messageHistoryIndexTable.closestIndex(peerId: peerId, namespace: namespace, below: range.lowerBound)
        let upper = postbox.messageHistoryIndexTable.closestIndex(peerId: peerId, namespace: namespace, above: range.upperBound)
        if let tag {
            return postbox.messageHistoryThreadTagsTable.indices(tag: tag, threadId: threadId, peerId: peerId, namespace: namespace, idRange: range, after: lower, before: upper, fromUpper: fromUpperBound, limit: limit)
        } else {
            return postbox.messageHistoryThreadsTable.indices(threadId: threadId, peerId: peerId, namespace: namespace, idRange: range, after: lower, before: upper, fromUpper: fromUpperBound, limit: limit)
        }
    }

    public func getPeerChatListIndex(_ peerId: PeerId) -> (PeerGroupId, ChatListIndex)? {
        assert(!self.disposed)
        return self.postbox?.chatListTable.getPeerChatListIndex(peerId: peerId)
    }
    
    public func getChatListPeers(groupId: PeerGroupId, filterPredicate: ChatListFilterPredicate?, additionalFilter: ((Peer) -> Bool)?) -> [Peer] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.chatListTable.getChatListPeers(postbox: postbox, currentTransaction: self, groupId: groupId, filterPredicate: filterPredicate, additionalFilter: additionalFilter)
        } else {
            return []
        }
    }
    
    public func getUnreadChatListPeerIds(groupId: PeerGroupId, filterPredicate: ChatListFilterPredicate?, additionalFilter: ((Peer) -> Bool)?, stopOnFirstMatch: Bool) -> [PeerId] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.chatListTable.getUnreadChatListPeerIds(postbox: postbox, currentTransaction: self, groupId: groupId, filterPredicate: filterPredicate, additionalFilter: additionalFilter, stopOnFirstMatch: stopOnFirstMatch)
        } else {
            return []
        }
    }
    
    public func updatePeerChatListInclusion(_ id: PeerId, inclusion: PeerChatListInclusion) {
        assert(!self.disposed)
        self.postbox?.updatePeerChatListInclusion(id, inclusion: inclusion)
    }
    
    public func removeAllChatListEntries(groupId: PeerGroupId, exceptPeerNamespace: PeerId.Namespace) {
        assert(!self.disposed)
        self.postbox?.removeAllChatListEntries(groupId: groupId, exceptPeerNamespace: exceptPeerNamespace)
    }
    
    public func chatListGetAllPeerIds() -> [PeerId] {
        assert(!self.disposed)
        return self.postbox?.chatListTable.getAllPeerIds() ?? []
    }
    
    public func chatListGetAllPeerIds(groupId: PeerGroupId) -> [PeerId] {
        assert(!self.disposed)
        return self.postbox?.chatListTable.getAllPeerIds(groupId: groupId) ?? []
    }
    
    public func updateCurrentPeerNotificationSettings(_ notificationSettings: [PeerId: PeerNotificationSettings]) {
        assert(!self.disposed)
        self.postbox?.updateCurrentPeerNotificationSettings(notificationSettings)
    }
    
    public func updatePendingPeerNotificationSettings(peerId: PeerId, settings: PeerNotificationSettings?) {
        assert(!self.disposed)
        self.postbox?.updatePendingPeerNotificationSettings(peerId: peerId, settings: settings)
    }
    
    public func resetAllPeerNotificationSettings(_ notificationSettings: PeerNotificationSettings) {
        assert(!self.disposed)
        self.postbox?.resetAllPeerNotificationSettings(notificationSettings)
    }
    
    public func getPeerIdsAndNotificationSettingsWithBehaviorTimestampLessThanOrEqualTo(_ timestamp: Int32) -> [(PeerId, PeerNotificationSettings)] {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return []
        }
        var result: [(PeerId, PeerNotificationSettings)] = []
        for peerId in postbox.peerNotificationSettingsBehaviorTable.getEarlierThanOrEqualTo(timestamp: timestamp) {
            if let notificationSettings = postbox.peerNotificationSettingsTable.getCurrent(peerId) {
                result.append((peerId, notificationSettings))
            }
        }
        return result
    }
    
    public func updatePeerCachedData(peerIds: Set<PeerId>, update: (PeerId, CachedPeerData?) -> CachedPeerData?) {
        assert(!self.disposed)
        self.postbox?.updatePeerCachedData(peerIds: peerIds, update: update)
    }
    
    public func getPeerCachedData(peerId: PeerId) -> CachedPeerData? {
        assert(!self.disposed)
        return self.postbox?.cachedPeerDataTable.get(peerId)
    }
    
    public func updatePeerPresencesInternal(presences: [PeerId: PeerPresence], merge: (PeerPresence, PeerPresence) -> PeerPresence) {
        assert(!self.disposed)
        self.postbox?.updatePeerPresences(presences: presences, merge: merge)
    }
    
    public func updatePeerPresenceInternal(peerId: PeerId, update: (PeerPresence) -> PeerPresence) {
        assert(!self.disposed)
        self.postbox?.updatePeerPresence(peerId: peerId, update: update)
    }
    
    public func getPeerPresence(peerId: PeerId) -> PeerPresence? {
        assert(!self.disposed)
        return self.postbox?.peerPresenceTable.get(peerId)
    }
    
    public func getContactPeerIds() -> Set<PeerId> {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.contactsTable.get()
        } else {
            return Set()
        }
    }
    
    public func isPeerContact(peerId: PeerId) -> Bool {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.contactsTable.isContact(peerId: peerId)
        } else {
            return false
        }
    }
    
    public func getRemoteContactCount() -> Int32 {
        assert(!self.disposed)
        return self.postbox?.metadataTable.getRemoteContactCount() ?? 0
    }
    
    public func replaceRemoteContactCount(_ count: Int32) {
        assert(!self.disposed)
        self.postbox?.replaceRemoteContactCount(count)
    }
    
    public func replaceContactPeerIds(_ peerIds: Set<PeerId>) {
        assert(!self.disposed)
        self.postbox?.replaceContactPeerIds(peerIds)
    }
    
    public func replaceAdditionalChatListItems(_ items: [AdditionalChatListItem]) {
        assert(!self.disposed)
        self.postbox?.replaceAdditionalChatListItems(items)
    }
    
    public func getAdditionalChatListItems() -> [AdditionalChatListItem] {
        assert(!self.disposed)
        return self.postbox?.additionalChatListItemsTable.get() ?? []
    }
    
    public func replaceRecentPeerIds(_ peerIds: [PeerId]) {
        assert(!self.disposed)
        self.postbox?.replaceRecentPeerIds(peerIds)
    }
    
    public func getRecentPeerIds() -> [PeerId] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.peerRatingTable.get()
        } else {
            return []
        }
    }
    
    public func updateMessage(_ id: MessageId, update: (Message) -> PostboxUpdateMessage) {
        assert(!self.disposed)
        self.postbox?.updateMessage(transaction: self, id: id, update: update)
    }
    
    public func offsetPendingMessagesTimestamps(lowerBound: MessageId, excludeIds: Set<MessageId>, timestamp: Int32) {
        assert(!self.disposed)
        self.postbox?.offsetPendingMessagesTimestamps(lowerBound: lowerBound, excludeIds: excludeIds, timestamp: timestamp)
    }
    
    public func updateMessageGroupingKeysAtomically(_ ids: [MessageId], groupingKey: Int64) {
        assert(!self.disposed)
        self.postbox?.updateMessageGroupingKeysAtomically(ids, groupingKey: groupingKey)
    }
    
    public func updateMedia(_ id: MediaId, update: Media?) -> Set<MessageIndex> {
        assert(!self.disposed)
        return self.postbox?.updateMedia(id, update: update) ?? Set()
    }
    
    public func storeMediaIfNotPresent(media: Media) {
        assert(!self.disposed)
        self.postbox?.storeMediaIfNotPresent(media: media)
    }
    
    public func replaceItemCollections(namespace: ItemCollectionId.Namespace, itemCollections: [(ItemCollectionId, ItemCollectionInfo, [ItemCollectionItem])]) {
        assert(!self.disposed)
        self.postbox?.replaceItemCollections(namespace: namespace, itemCollections: itemCollections)
    }
    
    public func replaceItemCollectionInfos(namespace: ItemCollectionId.Namespace, itemCollectionInfos: [(ItemCollectionId, ItemCollectionInfo)]) {
        assert(!self.disposed)
        self.postbox?.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: itemCollectionInfos)
    }
    
    public func replaceItemCollectionItems(collectionId: ItemCollectionId, items: [ItemCollectionItem]) {
        assert(!self.disposed)
        self.postbox?.replaceItemCollectionItems(collectionId: collectionId, items: items)
    }
    
    public func removeItemCollection(collectionId: ItemCollectionId) {
        assert(!self.disposed)
        self.postbox?.removeItemCollection(collectionId: collectionId)
    }
    
    public func getItemCollectionsInfos(namespace: ItemCollectionId.Namespace) -> [(ItemCollectionId, ItemCollectionInfo)] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.itemCollectionInfoTable.getInfos(namespace: namespace).map { ($0.1, $0.2) }
        } else {
            return []
        }
    }
    
    public func getItemCollectionInfo(collectionId: ItemCollectionId) -> ItemCollectionInfo? {
        assert(!self.disposed)
        return self.postbox?.itemCollectionInfoTable.getInfo(id: collectionId)
    }
    
    public func getItemCollectionItems(collectionId: ItemCollectionId) -> [ItemCollectionItem] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.itemCollectionItemTable.collectionItems(collectionId: collectionId)
        } else {
            return []
        }
    }
    
    public func getCollectionsItems(namespace: ItemCollectionId.Namespace) -> [(ItemCollectionId, ItemCollectionInfo, [ItemCollectionItem])] {
        assert(!self.disposed)
        if let postbox = postbox {
            let infos = postbox.itemCollectionInfoTable.getInfos(namespace: namespace)
            var result: [(ItemCollectionId, ItemCollectionInfo, [ItemCollectionItem])] = []
            for info in infos {
                let items = getItemCollectionItems(collectionId: info.1)
                result.append((info.1, info.2, items))
            }
            return result
        } else {
            return []
        }
    }
    
    public func getItemCollectionInfoItems(namespace: ItemCollectionId.Namespace, id: ItemCollectionId) -> (ItemCollectionInfo, [ItemCollectionItem])? {
        assert(!self.disposed)
        if let postbox = postbox {
            let infos = postbox.itemCollectionInfoTable.getInfos(namespace: namespace)
            for info in infos {
                if info.1 == id {
                    return (info.2, getItemCollectionItems(collectionId: id))
                }
            }
        }
        
        return nil
    }
    
    
    public func searchItemCollection(namespace: ItemCollectionId.Namespace, query: ItemCollectionSearchQuery) -> [ItemCollectionItem] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            let itemsByCollectionId = postbox.itemCollectionItemTable.searchIndexedItems(namespace: namespace, query: query)
            let infoIds = postbox.itemCollectionInfoTable.getIds(namespace: namespace)
            var infoIndices: [ItemCollectionId: Int] = [:]
            for i in 0 ..< infoIds.count {
                infoIndices[infoIds[i]] = i
            }
            let sortedKeys = itemsByCollectionId.keys.sorted(by: { lhs, rhs in
                if let lhsIndex = infoIndices[lhs], let rhsIndex = infoIndices[rhs] {
                    return lhsIndex < rhsIndex
                } else if let _ = infoIndices[lhs] {
                    return true
                } else {
                    return false
                }
            })
            var result: [ItemCollectionItem] = []
            for key in sortedKeys {
                result.append(contentsOf: itemsByCollectionId[key]!)
            }
            return result
        } else {
            return []
        }
    }
    
    public func replaceOrderedItemListItems(collectionId: Int32, items: [OrderedItemListEntry]) {
        assert(!self.disposed)
        self.postbox?.replaceOrderedItemListItems(collectionId: collectionId, items: items)
    }
    
    public func addOrMoveToFirstPositionOrderedItemListItem(collectionId: Int32, item: OrderedItemListEntry, removeTailIfCountExceeds: Int?) {
        assert(!self.disposed)
        self.postbox?.addOrMoveToFirstPositionOrderedItemListItem(collectionId: collectionId, item: item, removeTailIfCountExceeds: removeTailIfCountExceeds)
    }
    
    public func getOrderedListItemIds(collectionId: Int32) -> [MemoryBuffer] {
        assert(!self.disposed)
        if let postbox = postbox {
            return postbox.getOrderedListItemIds(collectionId: collectionId)
        } else {
            return []
        }
    }
    
    public func getOrderedListItems(collectionId: Int32) -> [OrderedItemListEntry] {
        assert(!self.disposed)
        if let postbox = postbox {
            return postbox.orderedItemListTable.getItems(collectionId: collectionId)
        } else {
            return []
        }
    }
    
    public func getOrderedItemListItem(collectionId: Int32, itemId: MemoryBuffer) -> OrderedItemListEntry? {
        assert(!self.disposed)
        return self.postbox?.getOrderedItemListItem(collectionId: collectionId, itemId: itemId)
    }
    
    public func updateOrderedItemListItem(collectionId: Int32, itemId: MemoryBuffer, item: CodableEntry) {
        assert(!self.disposed)
        self.postbox?.updateOrderedItemListItem(collectionId: collectionId, itemId: itemId, item: item)
    }
    
    public func removeOrderedItemListItem(collectionId: Int32, itemId: MemoryBuffer) {
        assert(!self.disposed)
        self.postbox?.removeOrderedItemListItem(collectionId: collectionId, itemId: itemId)
    }
    
    public func getMessage(_ id: MessageId) -> Message? {
        assert(!self.disposed)
        return self.postbox?.getMessage(id)
    }
    
    public func getMessageGroup(_ id: MessageId) -> [Message]? {
        assert(!self.disposed)
        return self.postbox?.getMessageGroup(at: id)
    }
    
    public func getMessageForwardedGroup(_ id: MessageId) -> [Message]? {
        assert(!self.disposed)
        return self.postbox?.getMessageForwardedGroup(id)
    }
    
    public func getMessageFailedGroup(_ id: MessageId) -> [Message]? {
        assert(!self.disposed)
        return self.postbox?.getMessageFailedGroup(id)
    }
    
    public func getMedia(_ id: MediaId) -> Media? {
        assert(!self.disposed)
        return self.postbox?.messageHistoryTable.getMedia(id)
    }
    
    public func findMessageIdByTimestamp(peerId: PeerId, namespace: MessageId.Namespace, timestamp: Int32) -> MessageId? {
        assert(!self.disposed)
        return self.postbox?.messageHistoryTable.findMessageId(peerId: peerId, namespace: namespace, timestamp: timestamp)
    }
    
    public func findClosestMessageIdByTimestamp(peerId: PeerId, timestamp: Int32) -> MessageId? {
        assert(!self.disposed)
        return self.postbox?.messageHistoryTable.findClosestMessageIndex(peerId: peerId, timestamp: timestamp)?.id
    }

    public func findMessageAtAbsoluteIndex(peerId: PeerId, namespace: MessageId.Namespace, index: Int) -> MessageIndex? {
        assert(!self.disposed)
        return self.postbox?.messageHistoryTable.findMessageAtAbsoluteIndex(peerId: peerId, namespace: namespace, index: index)
    }
    
    public func findRandomMessage(peerId: PeerId, namespace: MessageId.Namespace, tag: MessageTags, ignoreIds: ([MessageId], Set<MessageId>)) -> MessageIndex? {
        assert(!self.disposed)
        return self.postbox?.messageHistoryTable.findRandomMessage(peerId: peerId, namespace: namespace, tag: tag, ignoreIds: ignoreIds)
    }

    public func firstMessageInRange(peerId: PeerId, namespace: MessageId.Namespace, tag: MessageTags, timestampMax: Int32, timestampMin: Int32) -> Message? {
        assert(!self.disposed)
        if let message = self.postbox?.messageHistoryTable.firstMessageInRange(peerId: peerId, namespace: namespace, tag: tag, timestampMax: timestampMax, timestampMin: timestampMin) {
            return self.postbox?.renderIntermediateMessage(message)
        } else {
            return nil
        }
    }
    
    public func filterStoredMessageIds(_ messageIds: Set<MessageId>) -> Set<MessageId> {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.filterStoredMessageIds(messageIds)
        }
        return Set()
    }
    
    public func filterStoredMediaIds(namespace: MediaId.Namespace, ids: Set<Int64>) -> Set<Int64> {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.filterStoredMediaIds(namespace: namespace, ids: ids)
        }
        return Set()
    }
    
    public func storedMessageId(peerId: PeerId, namespace: MessageId.Namespace, timestamp: Int32) -> MessageId? {
        assert(!self.disposed)
        return self.postbox?.storedMessageId(peerId: peerId, namespace: namespace, timestamp: timestamp)
    }
    
    public func putItemCacheEntry(id: ItemCacheEntryId, entry: CodableEntry) {
        assert(!self.disposed)
        self.postbox?.putItemCacheEntry(id: id, entry: entry)
    }
    
    public func removeItemCacheEntry(id: ItemCacheEntryId) {
        assert(!self.disposed)
        self.postbox?.removeItemCacheEntry(id: id)
    }
    
    public func retrieveItemCacheEntry(id: ItemCacheEntryId) -> CodableEntry? {
        assert(!self.disposed)
        return self.postbox?.retrieveItemCacheEntry(id: id)
    }
    
    public func clearItemCacheCollection(collectionId: ItemCacheCollectionId) {
        assert(!self.disposed)
        self.postbox?.clearItemCacheCollection(collectionId: collectionId)
    }
    
    public func operationLogGetNextEntryLocalIndex(peerId: PeerId, tag: PeerOperationLogTag) -> Int32 {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.operationLogGetNextEntryLocalIndex(peerId: peerId, tag: tag)
        } else {
            return 0
        }
    }
    
    public func operationLogResetIndices(peerId: PeerId, tag: PeerOperationLogTag, nextTagLocalIndex: Int32) {
        assert(!self.disposed)
        self.postbox?.peerOperationLogTable.resetIndices(peerId: peerId, tag: tag, nextTagLocalIndex: nextTagLocalIndex)
    }
    
    public func operationLogAddEntry(peerId: PeerId, tag: PeerOperationLogTag, tagLocalIndex: StorePeerOperationLogEntryTagLocalIndex, tagMergedIndex: StorePeerOperationLogEntryTagMergedIndex, contents: PostboxCoding) {
        assert(!self.disposed)
        self.postbox?.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: tagLocalIndex, tagMergedIndex: tagMergedIndex, contents: contents)
    }
    
    public func operationLogRemoveEntry(peerId: PeerId, tag: PeerOperationLogTag, tagLocalIndex: Int32) -> Bool {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.operationLogRemoveEntry(peerId: peerId, tag: tag, tagLocalIndex: tagLocalIndex)
        } else {
            return false
        }
    }
    
    public func operationLogRemoveAllEntries(peerId: PeerId, tag: PeerOperationLogTag) {
        assert(!self.disposed)
        self.postbox?.operationLogRemoveAllEntries(peerId: peerId, tag: tag)
    }
    
    public func operationLogRemoveEntries(peerId: PeerId, tag: PeerOperationLogTag, withTagLocalIndicesEqualToOrLowerThan maxTagLocalIndex: Int32) {
        assert(!self.disposed)
        self.postbox?.operationLogRemoveEntries(peerId: peerId, tag: tag, withTagLocalIndicesEqualToOrLowerThan: maxTagLocalIndex)
    }
    
    public func operationLogUpdateEntry(peerId: PeerId, tag: PeerOperationLogTag, tagLocalIndex: Int32, _ f: (PeerOperationLogEntry?) -> PeerOperationLogEntryUpdate) {
        assert(!self.disposed)
        self.postbox?.operationLogUpdateEntry(peerId: peerId, tag: tag, tagLocalIndex: tagLocalIndex, f)
    }
    
    public func operationLogEnumerateEntries(peerId: PeerId, tag: PeerOperationLogTag, _ f: (PeerOperationLogEntry) -> Bool) {
        assert(!self.disposed)
        self.postbox?.operationLogEnumerateEntries(peerId: peerId, tag: tag, f)
    }
    
    public func enumeratePreferencesEntries(_ f: (PreferencesEntry) -> Bool) {
        assert(!self.disposed)
        self.postbox?.enumeratePreferencesEntries(f)
    }
    
    public func getPreferencesEntry(key: ValueBoxKey) -> PreferencesEntry? {
        assert(!self.disposed)
        return self.postbox?.getPreferencesEntry(key: key)
    }
    
    public func setPreferencesEntry(key: ValueBoxKey, value: PreferencesEntry?) {
        assert(!self.disposed)
        self.postbox?.setPreferencesEntry(key: key, value: value)
    }
    
    public func updatePreferencesEntry(key: ValueBoxKey, _ f: (PreferencesEntry?) -> PreferencesEntry?) {
        assert(!self.disposed)
        self.postbox?.setPreferencesEntry(key: key, value: f(self.postbox?.getPreferencesEntry(key: key)))
    }

    public func globalNotificationSettingsUpdated() {
        assert(!self.disposed)
        self.postbox?.globalNotificationSettingsUpdated()
    }
    
    public func getPinnedItemIds(groupId: PeerGroupId) -> [PinnedItemId] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.getPinnedItemIds(groupId: groupId)
        } else {
            return []
        }
    }
    
    public func setPinnedItemIds(groupId: PeerGroupId, itemIds: [PinnedItemId]) {
        assert(!self.disposed)
        if let postbox = self.postbox {
            postbox.setPinnedItemIds(groupId: groupId, itemIds: itemIds)
        }
    }
    
    public func getTotalUnreadState(groupId: PeerGroupId) -> ChatListTotalUnreadState {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.messageHistoryMetadataTable.getTotalUnreadState(groupId: groupId)
        } else {
            return ChatListTotalUnreadState(absoluteCounters: [:], filteredCounters: [:])
        }
    }
    
    public func getChatCountMatchingPredicate(_ predicate: ChatListFilterPredicate) -> Int {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return 0
        }
        var includedPeerIds: [PeerId: Bool] = [:]
        for peerId in predicate.includePeerIds {
            includedPeerIds[peerId] = false
        }
        
        var count = 0
        
        let globalNotificationSettings = self.getGlobalNotificationSettings()
        
        var groupIds: [PeerGroupId] = [.root]
        groupIds.append(contentsOf: predicate.includeAdditionalPeerGroupIds)
        for groupId in groupIds {
            count += postbox.chatListTable.countWithPredicate(groupId: groupId, predicate: { peerId in
                if let peer = postbox.peerTable.get(peerId) {
                    let isUnread = postbox.readStateTable.getCombinedState(peerId)?.isUnread ?? false
                    let notificationsPeerId = peer.notificationSettingsPeerId ?? peerId
                    let isContact = postbox.contactsTable.isContact(peerId: notificationsPeerId)
                    let isRemovedFromTotalUnreadCount = resolvedIsRemovedFromTotalUnreadCount(globalSettings: globalNotificationSettings, peer: peer, peerSettings: postbox.peerNotificationSettingsTable.getEffective(notificationsPeerId))
                    let messageCounterResult = resolveChatListMessageCounterResult(postbox: postbox, peerId: peer.id, kind: predicate.messageCounterKind)
                    
                    if predicate.includes(peer: peer, groupId: groupId, isRemovedFromTotalUnreadCount: isRemovedFromTotalUnreadCount, isUnread: isUnread, isContact: isContact, messageCounterResult: messageCounterResult) {
                        includedPeerIds[peer.id] = true
                        return true
                    } else {
                        return false
                    }
                } else {
                    return false
                }
            })
        }
        for (peerId, included) in includedPeerIds {
            if !included {
                if postbox.chatListTable.getPeerChatListIndex(peerId: peerId) != nil {
                    count += 1
                }
            }
        }
        return count
    }
    
    public func enumerateMediaMessages(lowerBound: MessageIndex?, upperBound: MessageIndex?, limit: Int) -> (messagesByMediaId: [MediaId: [MessageId]], mediaMap: [MediaId: Media], nextLowerBound: MessageIndex?) {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.messageHistoryTable.enumerateMediaMessages(lowerBound: lowerBound, upperBound: upperBound, limit: limit)
        } else {
            return ([:], [:], nil)
        }
    }
    
    public func enumerateMedia(lowerBound: MessageIndex?, upperBound: MessageIndex?, limit: Int) -> ([PeerId: Set<MediaId>], [MediaId: Media], MessageIndex?) {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.messageHistoryTable.enumerateMedia(lowerBound: lowerBound, upperBound: upperBound, limit: limit)
        } else {
            return ([:], [:], nil)
        }
    }
    
    public func replaceGlobalMessageTagsHole(globalTags: GlobalMessageTags, index: MessageIndex, with updatedIndex: MessageIndex?, messages: [StoreMessage]) {
        assert(!self.disposed)
        self.postbox?.replaceGlobalMessageTagsHole(transaction: self, globalTags: globalTags, index: index, with: updatedIndex, messages: messages)
    }
    
    public func searchMessages(peerId: PeerId?, query: String, tags: MessageTags?) -> [Message] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.searchMessages(peerId: peerId, query: query, tags: tags)
        } else {
            return []
        }
    }
    
    public func unorderedItemListScan(tag: UnorderedItemListEntryTag, _ f: (UnorderedItemListEntry) -> Void) {
        if let postbox = self.postbox {
            postbox.unorderedItemListTable.scan(tag: tag, f)
        }
    }
    
    public func unorderedItemListDifference(tag: UnorderedItemListEntryTag, updatedEntryInfos: [ValueBoxKey: UnorderedItemListEntryInfo]) -> (metaInfo: UnorderedItemListTagMetaInfo?, added: [ValueBoxKey], removed: [UnorderedItemListEntry], updated: [UnorderedItemListEntry]) {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.unorderedItemListTable.difference(tag: tag, updatedEntryInfos: updatedEntryInfos)
        } else {
            return (nil, [], [], [])
        }
    }
    
    public func unorderedItemListApplyDifference(tag: UnorderedItemListEntryTag, previousInfo: UnorderedItemListTagMetaInfo?, updatedInfo: UnorderedItemListTagMetaInfo, setItems: [UnorderedItemListEntry], removeItemIds: [ValueBoxKey]) -> Bool {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.unorderedItemListTable.applyDifference(tag: tag, previousInfo: previousInfo, updatedInfo: updatedInfo, setItems: setItems, removeItemIds: removeItemIds)
        } else {
            return false
        }
    }
    
    public func getAllNoticeEntries() -> [ValueBoxKey: CodableEntry] {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.noticeTable.getAll()
        } else {
            return [:]
        }
    }
    
    public func getNoticeEntry(key: NoticeEntryKey) -> CodableEntry? {
        assert(!self.disposed)
        if let postbox = self.postbox {
            return postbox.noticeTable.get(key: key)
        } else {
            return nil
        }
    }
    
    public func setNoticeEntry(key: NoticeEntryKey, value: CodableEntry?) {
        assert(!self.disposed)
        self.postbox?.setNoticeEntry(key: key, value: value)
    }
    
    public func clearNoticeEntries() {
        assert(!self.disposed)
        self.postbox?.clearNoticeEntries()
    }
    
    public func setPendingMessageAction(type: PendingMessageActionType, id: MessageId, action: PendingMessageActionData?) {
        assert(!self.disposed)
        self.postbox?.setPendingMessageAction(type: type, id: id, action: action)
    }
    
    public func getPendingMessageAction(type: PendingMessageActionType, id: MessageId) -> PendingMessageActionData? {
        assert(!self.disposed)
        return self.postbox?.getPendingMessageAction(type: type, id: id)
    }

    public func getPendingMessageActions(type: PendingMessageActionType) -> [PendingMessageActionsEntry] {
        assert(!self.disposed)
        return self.postbox?.pendingMessageActionsTable.getActions(type: type) ?? []
    }
    
    public func getMessageTagSummary(peerId: PeerId, threadId: Int64?, tagMask: MessageTags, namespace: MessageId.Namespace, customTag: MemoryBuffer?) -> MessageHistoryTagNamespaceSummary? {
        assert(!self.disposed)
        return self.postbox?.messageHistoryTagsSummaryTable.get(MessageHistoryTagsSummaryKey(tag: tagMask, peerId: peerId, threadId: threadId, namespace: namespace, customTag: customTag))
    }
    
    public func getMessageTagSummaryCustomTags(peerId: PeerId, threadId: Int64?, tagMask: MessageTags, namespace: MessageId.Namespace) -> [MemoryBuffer] {
        assert(!self.disposed)
        return self.postbox!.messageHistoryTagsSummaryTable.getCustomTags(tag: tagMask, peerId: peerId, threadId: threadId, namespace: namespace)
    }
    
    public func replaceMessageTagSummary(peerId: PeerId, threadId: Int64?, tagMask: MessageTags, namespace: MessageId.Namespace, customTag: MemoryBuffer?, count: Int32, maxId: MessageId.Id) {
        assert(!self.disposed)
        self.postbox?.replaceMessageTagSummary(peerId: peerId, threadId: threadId, tagMask: tagMask, namespace: namespace, customTag: customTag, count: count, maxId: maxId)
    }

    // MARK: - Unread counters (`MessageCountersIndex`)

    /// The one-time counter conversion as the first transaction at open runs it (`convertLegacyMessageCountersIfNeeded`);
    /// `asIfUnconverted` clears the database's mark first, as on one from before counters (tests). Whether the database
    /// is marked converted after it.
    @discardableResult
    func runLegacyMessageCounterConversion(asIfUnconverted: Bool) -> Bool {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return false
        }
        if asIfUnconverted {
            postbox.metadataTable.setMessageCountersConverted(false)
        }
        convertLegacyMessageCountersIfNeeded(postbox: postbox, transaction: self)
        return postbox.metadataTable.messageCountersConverted()
    }

    public func getMessageCounterStats(_ key: MessageCounterKey) -> MessageCounterStats? {
        assert(!self.disposed)
        return self.postbox?.messageCountersIndex.stats(key)
    }

    /// Moves with every change of the key's membership or count, not with confirmation (a confirmation request
    /// compares it to tell an answer that raced an update); nil without stats.
    public func getMessageCounterVersion(_ key: MessageCounterKey) -> Int32? {
        assert(!self.disposed)
        return self.postbox?.messageCountersIndex.version(key)
    }

    /// The mark of the counter changes noted so far in this process: a change of membership or count after it is
    /// `messageCounterChanged(_:since:)`; a confirmation is none.
    public func messageCounterChangeMark() -> Int64 {
        assert(!self.disposed)
        return self.postbox?.messageCountersIndex.changes.mark ?? 0
    }

    /// Whether `key`'s membership or count changed after `mark` (`messageCounterChangeMark`).
    public func messageCounterChanged(_ key: MessageCounterKey, since mark: Int64) -> Bool {
        assert(!self.disposed)
        return self.postbox?.messageCountersIndex.changes.changed(key, since: mark) ?? false
    }

    /// Every key of the chat that has stats: the chat's own and its threads'.
    public func getMessageCounterKeys(peerId: PeerId) -> [MessageCounterKey] {
        assert(!self.disposed)
        return self.postbox?.messageCountersIndex.keysWithStats(peerId: peerId) ?? []
    }

    /// Every key with stats, of every peer, that `filter` takes (a full scan).
    public func getMessageCounterKeys(where filter: (MessageCounterKey) -> Bool) -> [MessageCounterKey] {
        assert(!self.disposed)
        return self.postbox?.messageCountersIndex.keysWithStats(where: filter) ?? []
    }

    /// Notes a clear of `key` at `time` (a read-all's commit, a read's acknowledgement), in memory, with the key's version
    /// as it is now.
    public func noteMessageCounterClear(_ key: MessageCounterKey, at time: Double) {
        assert(!self.disposed)
        self.postbox?.messageCountersIndex.noteClear(key, at: time)
    }

    /// The chat's history anchor in `namespace` (`MessageHistoryAnchor`); nil for a chat that keeps none. The first read
    /// of a chat with none stored takes the seed's initial anchor and stores it.
    public func getMessageHistoryAnchor(peerId: PeerId, namespace: MessageId.Namespace) -> MessageHistoryAnchor? {
        assert(!self.disposed)
        return self.postbox?.messageHistoryAnchor(transaction: self, peerId: peerId, namespace: namespace)
    }

    /// Sets the chat's history anchor in `namespace`; nothing for a chat that keeps none.
    public func setMessageHistoryAnchor(peerId: PeerId, namespace: MessageId.Namespace, anchor: MessageHistoryAnchor) {
        assert(!self.disposed)
        self.postbox?.setMessageHistoryAnchor(peerId: peerId, namespace: namespace, anchor: anchor)
    }

    /// A thread's fill mark: the newest id a fill of the thread's own space saw with nothing unproven below it, so every
    /// message of the thread made since has a higher id; nil when it has none. `addHoleInEverySpace` starts the thread's
    /// hole above it.
    public func getMessageHistoryThreadFillMark(peerId: PeerId, threadId: Int64, namespace: MessageId.Namespace) -> MessageId.Id? {
        assert(!self.disposed)
        return self.postbox?.messageHistoryMetadataTable.threadFillMark(peerId: peerId, threadId: threadId, namespace: namespace)
    }

    /// Raises a thread's fill mark to `id` (never lowers it), after a fill of the thread's own space that closed `closed`
    /// and whose page's newest id is `id`: only when every id from just above the thread's floor (the higher of the chat's
    /// anchor and the mark) to `id` is closed by the fill or lies in one of the thread's holes. A page above ids the
    /// thread holds no hole over (closed to its top earlier, then made unseen) proves nothing of them. Returns whether the
    /// mark is at least `id` now.
    @discardableResult
    public func raiseMessageHistoryThreadFillMark(peerId: PeerId, threadId: Int64, namespace: MessageId.Namespace, closed: IndexSet, to id: MessageId.Id) -> Bool {
        assert(!self.disposed)
        return self.postbox?.raiseMessageHistoryThreadFillMark(peerId: peerId, threadId: threadId, namespace: namespace, closed: closed, to: id) ?? false
    }

    /// Notes a write of `key` from an answer at `answerPts` ahead of the store, in memory, with the key's version as this
    /// transaction commits.
    public func noteMessageCounterWriteAhead(_ key: MessageCounterKey, answerPts: Int32) {
        assert(!self.disposed)
        self.postbox?.messageCountersIndex.noteWriteAhead(key, answerPts: answerPts)
    }

    /// Drops `key`'s note (`noteMessageCounterWriteAhead`): a later write not ahead of the store superseded it.
    public func dropMessageCounterWriteAhead(_ key: MessageCounterKey) {
        assert(!self.disposed)
        self.postbox?.messageCountersIndex.dropWriteAhead(key)
    }

    /// The keys noted by `noteMessageCounterWriteAhead` whose version moved since, each taken once; a note whose store
    /// `caughtUp` with its answer's pts is dropped.
    public func takeMessageCounterKeysMovedBeforeCatchingUp(caughtUp: (MessageCounterKey, Int32) -> Bool) -> [MessageCounterKey] {
        assert(!self.disposed)
        return self.postbox?.messageCountersIndex.takeKeysMovedBeforeCatchingUp(caughtUp: caughtUp) ?? []
    }

    /// The keys cleared at or after `since` whose version moved since their clear, each taken once.
    public func takeMessageCounterKeysMovedAfterClear(since: Double) -> [MessageCounterKey] {
        assert(!self.disposed)
        return self.postbox?.messageCountersIndex.takeKeysMovedAfterClear(since: since) ?? []
    }

    public func getMessageCounterHoles(_ key: MessageCounterKey) -> [ClosedRange<MessageId.Id>] {
        assert(!self.disposed)
        return self.postbox?.messageCountersIndex.holes(key) ?? []
    }

    public func getMessageCounterMembers(_ key: MessageCounterKey, from: MessageId.Id, limit: Int) -> [MessageId.Id] {
        assert(!self.disposed)
        return self.postbox?.messageCountersIndex.members(key, from: from, limit: limit) ?? []
    }

    /// A reset of the key: its ids cleared, one hole `[1, holeUpperBound]`, the count. The answer's own messages, stored
    /// after this in the same transaction, are counted members without unconfirming it.
    public func resetMessageCounter(_ key: MessageCounterKey, holeUpperBound: MessageId.Id, count: Int32, confirmed: Bool, answerMessageIds: [MessageId.Id]) {
        assert(!self.disposed)
        self.postbox?.resetMessageCounter(key, holeUpperBound: holeUpperBound, count: count, confirmed: confirmed, answerMessageIds: answerMessageIds)
    }

    /// The server acknowledged a read of the key's here (one message's, or a read-all): its version moves and a page in
    /// flight sees a change, the stats as they are. An answer the server gave before it had the read takes nothing.
    public func touchMessageCounter(_ key: MessageCounterKey) {
        assert(!self.disposed)
        self.postbox?.messageCountersIndex.touch(key)
    }

    public func setMessageCounterConfirmed(_ key: MessageCounterKey, confirmed: Bool) {
        assert(!self.disposed)
        self.postbox?.messageCountersIndex.setConfirmed(key, confirmed)
    }

    /// Every confirmed counter key but `keys` unconfirmed (an account reset's: it wrote `keys`, and the updates it
    /// skipped may have changed the rest).
    public func unconfirmMessageCounters(except keys: Set<MessageCounterKey>) {
        assert(!self.disposed)
        self.postbox?.messageCountersIndex.unconfirmAll(except: keys)
    }

    /// A change of membership of a message that is not stored (an update about it); a stored message changes through
    /// `updateMessage`.
    public func setUnstoredMessageCounterMembership(_ key: MessageCounterKey, id: MessageId.Id, isMember: Bool) {
        assert(!self.disposed)
        self.postbox?.setUnstoredMessageCounterMembership(key, id: id, isMember: isMember)
    }

    /// A page listing every member of the key in `range`: those ids become counted members (their messages may be
    /// stored before, after or not at all) and the range stops being a hole. `count` is the page's server count, if it
    /// carries one.
    public func fillMessageCounterHole(_ key: MessageCounterKey, range: ClosedRange<MessageId.Id>, memberIds: [MessageId.Id], count: Int32?) {
        assert(!self.disposed)
        self.postbox?.messageCountersIndex.fillHole(key, range: range, memberIds: memberIds, count: count)
    }
    
    public func getPendingMessageActionsSummary(peerId: PeerId, type: PendingMessageActionType, namespace: MessageId.Namespace) -> Int32? {
        assert(!self.disposed)
        return self.postbox?.pendingMessageActionsMetadataTable.getCount(.peerNamespaceAction(peerId, namespace, type))
    }
    
    public func getMessageIndicesWithTag(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, tag: MessageTags) -> [MessageIndex] {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return []
        }
        if let threadId = threadId {
            return postbox.messageHistoryThreadTagsTable.earlierIndices(tag: tag, threadId: threadId, peerId: peerId, namespace: namespace, index: nil, includeFrom: false, count: 1000)
        } else {
            return postbox.messageHistoryTagsTable.earlierIndices(tag: tag, peerId: peerId, namespace: namespace, index: nil, includeFrom: false, count: 1000)
        }
    }
    
    public func getMessages(peerId: PeerId, namespace: MessageId.Namespace, from: MessageIndex, includeFrom: Bool, to: MessageIndex, limit: Int) -> [Message] {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return []
        }
        return postbox.messageHistoryTable.fetch(peerId: peerId, namespace: namespace, tag: nil, customTag: nil, threadId: nil, from: from, includeFrom: includeFrom, to: to, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), limit: limit).map(postbox.renderIntermediateMessage(_:))
    }

    public func getMessagesWithThreadId(peerId: PeerId, namespace: MessageId.Namespace, threadId: Int64, from: MessageIndex, includeFrom: Bool, to: MessageIndex, limit: Int) -> [Message] {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return []
        }
        return postbox.messageHistoryTable.fetch(peerId: peerId, namespace: namespace, tag: nil, customTag: nil, threadId: threadId, from: from, includeFrom: includeFrom, to: to, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), limit: limit).map(postbox.renderIntermediateMessage(_:))
    }
    
    public func getMessagesWithCustomTag(peerId: PeerId, namespace: MessageId.Namespace, threadId: Int64?, customTag: MemoryBuffer, from: MessageIndex, includeFrom: Bool, to: MessageIndex, limit: Int) -> [Message] {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return []
        }
        return postbox.messageHistoryTable.fetch(peerId: peerId, namespace: namespace, tag: nil, customTag: customTag, threadId: threadId, from: from, includeFrom: includeFrom, to: to, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), limit: limit).map(postbox.renderIntermediateMessage(_:))
    }
    
    public func scanMessages(peerId: PeerId, namespace: MessageId.Namespace, tag: MessageTags, _ f: (Message) -> Bool) {
        assert(!self.disposed)
        self.postbox?.scanMessages(peerId: peerId, namespace: namespace, tag: tag, f)
    }
    
    public func scanMessages(peerId: PeerId, threadId: Int64, namespace: MessageId.Namespace, tag: MessageTags, _ f: (Message) -> Bool) {
        assert(!self.disposed)
        self.postbox?.scanMessages(peerId: peerId, threadId: threadId, namespace: namespace, tag: tag, f)
    }

    public func scanTopMessages(peerId: PeerId, namespace: MessageId.Namespace, limit: Int, _ f: (Message) -> Bool) {
        assert(!self.disposed)
        self.postbox?.scanTopMessages(peerId: peerId, namespace: namespace, limit: limit, f)
    }
    
    public func scanMessageAttributes(peerId: PeerId, namespace: MessageId.Namespace, limit: Int, _ f: (MessageId, [MessageAttribute]) -> Bool) {
        self.postbox?.scanMessageAttributes(peerId: peerId, namespace: namespace, limit: limit, f)
    }
    
    public func getMessagesHistoryViewState(input: MessageHistoryViewInput, ignoreMessagesInTimestampRange: ClosedRange<Int32>?, ignoreMessageIds: Set<MessageId>, count: Int, clipHoles: Bool, anchor: HistoryViewInputAnchor, namespaces: MessageIdNamespaces) -> MessageHistoryView {
        precondition(!self.disposed)
        guard let postbox = self.postbox else {
            preconditionFailure()
        }
        
        precondition(postbox.queue.isCurrent())
        
        var view: MessageHistoryView?
        
        let subscriber: Subscriber<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> = Subscriber(next: { next in
            view = next.0
        }, error: { _ in }, completed: {})
        
        // A view read once and disposed in the transaction tracks no holes: a tracked one still reached the holes view
        // for that instant, where the hole managers took it for an open view's and filled it (M5b). `isLoading` does
        // not depend on it.
        let disposable = postbox.syncAroundMessageHistoryViewForPeerId(subscriber: subscriber, peerIds: input, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, count: count, trackHoles: false, clipHoles: clipHoles, anchor: anchor, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: namespaces, orderStatistics: MessageHistoryViewOrderStatistics(), additionalData: [], useRootInterfaceStateForThread: false)
        disposable.dispose()
        
        return view!
    }
    
    public func invalidateMessageHistoryTagsSummary(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, tagMask: MessageTags, customTag: MemoryBuffer?) {
        assert(!self.disposed)
        self.postbox?.invalidateMessageHistoryTagsSummary(peerId: peerId, threadId: threadId, namespace: namespace, tagMask: tagMask, customTag: customTag)
    }
    
    public func removeInvalidatedMessageHistoryTagsSummaryEntry(_ entry: InvalidatedMessageHistoryTagsSummaryEntry) {
        assert(!self.disposed)
        self.postbox?.removeInvalidatedMessageHistoryTagsSummaryEntry(entry)
    }
    
    public func removeInvalidatedMessageHistoryTagsSummaryEntriesWithCustomTags(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, tagMask: MessageTags) {
        self.postbox?.removeInvalidatedMessageHistoryTagsSummaryEntriesWithCustomTags(peerId: peerId, threadId: threadId, namespace: namespace, tagMask: tagMask)
    }
    
    public func getRelativeUnreadChatListIndex(filtered: Bool, position: ChatListRelativePosition, groupId: PeerGroupId) -> ChatListIndex? {
        assert(!self.disposed)
        return self.postbox?.getRelativeUnreadChatListIndex(currentTransaction: self, filtered: filtered, position: position, groupId: groupId)
    }
    
    public func getDeviceContactImportInfo(_ identifier: ValueBoxKey) -> PostboxCoding? {
        assert(!self.disposed)
        return self.postbox?.deviceContactImportInfoTable.get(identifier)
    }
    
    public func setDeviceContactImportInfo(_ identifier: ValueBoxKey, value: PostboxCoding?) {
        assert(!self.disposed)
        self.postbox?.deviceContactImportInfoTable.set(identifier, value: value)
    }
    
    public func getDeviceContactImportInfoIdentifiers() -> [ValueBoxKey] {
        assert(!self.disposed)
        return self.postbox?.deviceContactImportInfoTable.getIdentifiers() ?? []
    }
    
    public func clearDeviceContactImportInfoIdentifiers() {
        assert(!self.disposed)
        self.postbox?.clearDeviceContactImportInfoIdentifiers()
    }
    
    /// Changes whenever this process writes the device contact import records, so that an index built
    /// from them can be kept until then.
    public func getDeviceContactImportInfoVersion() -> Int {
        assert(!self.disposed)
        return self.postbox?.deviceContactImportInfoTable.version ?? 0
    }
    
    public func enumerateDeviceContactImportInfoItems(_ f: (ValueBoxKey, PostboxCoding) -> Bool) {
        assert(!self.disposed)
        self.postbox?.deviceContactImportInfoTable.enumerateDeviceContactImportInfoItems(f)
    }
        
    public func getChatListNamespaceEntries(groupId: PeerGroupId, namespace: MessageId.Namespace, summaryTag: MessageTags?) -> [ChatListNamespaceEntry] {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return []
        }
        return postbox.chatListTable.getNamespaceEntries(groupId: groupId, namespace: namespace, summaryTag: summaryTag, messageIndexTable: postbox.messageHistoryIndexTable, messageHistoryTable: postbox.messageHistoryTable, peerChatInterfaceStateTable: postbox.peerChatInterfaceStateTable, readStateTable: postbox.readStateTable, summaryTable: postbox.messageHistoryTagsSummaryTable)
    }
    
    public func getTopChatListEntries(groupId: PeerGroupId, count: Int) -> [RenderedPeer] {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return []
        }
        return postbox.chatListTable.earlierEntryInfos(groupId: groupId, index: nil, messageHistoryTable: postbox.messageHistoryTable, peerChatInterfaceStateTable: postbox.peerChatInterfaceStateTable, count: count).compactMap { entry -> RenderedPeer? in
            switch entry {
            case let .message(index, _):
                if let peer = self.getPeer(index.messageIndex.id.peerId) {
                    return RenderedPeer(peer: peer)
                } else {
                    return nil
                }
            case .hole:
                return nil
            }
        }
    }
    
    /// A chat list's top `count` entries as stored, in list order (pinned first): each chat's index, whether or not
    /// its peer is stored (`getTopChatListEntries` leaves such a chat out), and whether a hole lies among them.
    public func getTopChatListIndices(groupId: PeerGroupId, count: Int) -> (indices: [ChatListIndex], holeAmong: Bool) {
        assert(!self.disposed)
        guard let postbox = self.postbox else {
            return ([], false)
        }
        var indices: [ChatListIndex] = []
        var holeAmong = false
        for entry in postbox.chatListTable.earlierEntryInfos(groupId: groupId, index: nil, messageHistoryTable: postbox.messageHistoryTable, peerChatInterfaceStateTable: postbox.peerChatInterfaceStateTable, count: count) {
            switch entry {
            case let .message(index, _):
                indices.append(index)
            case .hole:
                holeAmong = true
            }
        }
        return (indices, holeAmong)
    }
    
    public func addHolesEverywhere(peerNamespaces: [PeerId.Namespace], holeNamespace: MessageId.Namespace) {
        assert(!self.disposed)
        self.postbox?.addHolesEverywhere(peerNamespaces: peerNamespaces, holeNamespace: holeNamespace)
    }
    
    public func resetCustomTagHoles() {
        assert(!self.disposed)
        self.postbox?.resetCustomTagHoles()
    }
    
    public func reindexUnreadCounters() {
        assert(!self.disposed)
        self.postbox?.reindexUnreadCounters(currentTransaction: self)
    }
    
    public func searchPeers(query: String, predicate: ChatListFilterPredicate?) -> [RenderedPeer] {
        assert(!self.disposed)
        return self.postbox?.searchPeers(transaction: self, query: query, predicate: predicate) ?? []
    }

    public func clearTimestampBasedAttribute(id: MessageId, tag: UInt16) {
        assert(!self.disposed)
        self.postbox?.clearTimestampBasedAttribute(id: id, tag: tag)
    }
    
    public func removePeerTimeoutAttributeEntry(peerId: PeerId, timestamp: UInt32) {
        assert(!self.disposed)
        self.postbox?.removePeerTimeoutAttributeEntry(peerId: peerId, timestamp: timestamp)
    }
    
    public func getMessageHistoryThreadIndex(peerId: PeerId, limit: Int) -> [(threadId: Int64, index: MessageIndex, info: StoredMessageHistoryThreadInfo)] {
        assert(!self.disposed)
        return self.postbox!.messageHistoryThreadIndexTable.fetch(peerId: peerId, namespace: 0, start: .upperBound, end: .lowerBound, limit: limit)
    }
    
    public func getMessageHistoryThreadTopMessage(peerId: PeerId, threadId: Int64, namespaces: Set<MessageId.Namespace>) -> MessageIndex? {
        assert(!self.disposed)
        return self.postbox!.messageHistoryThreadsTable.getTop(peerId: peerId, threadId: threadId, namespaces: namespaces)
    }
    
    public func holeLowerBoundForTopValidRange(peerId: PeerId, threadId: Int64, namespace: MessageId.Namespace, space: MessageHistoryHoleSpace) -> MessageId.Id {
        assert(!self.disposed)
        return self.postbox!.messageHistoryThreadsTable.holeLowerBoundForTopValidRange(peerId: peerId, threadId: threadId, namespace: namespace, space: space, holeIndexTable: self.postbox!.messageHistoryThreadHoleIndexTable)
    }
    
    public func getMessageHistoryThreadInfo(peerId: PeerId, threadId: Int64) -> StoredMessageHistoryThreadInfo? {
        assert(!self.disposed)
        return self.postbox!.messageHistoryThreadIndexTable.get(peerId: peerId, threadId: threadId)
    }
    
    public func setMessageHistoryThreadInfo(peerId: PeerId, threadId: Int64, info: StoredMessageHistoryThreadInfo?) {
        assert(!self.disposed)
        self.postbox!.messageHistoryThreadIndexTable.set(peerId: peerId, threadId: threadId, info: info)
    }
    
    public func setMessageHistoryThreads(peerId: PeerId) -> [Int64] {
        assert(!self.disposed)
        return self.postbox!.messageHistoryThreadIndexTable.getAll(peerId: peerId).map(\.threadId)
    }
    
    public func getPeerThreadCombinedState(peerId: PeerId) -> StoredPeerThreadCombinedState? {
        assert(!self.disposed)
        return self.postbox!.peerThreadCombinedStateTable.get(peerId: peerId)
    }
    
    public func setPeerThreadCombinedState(peerId: PeerId, state: StoredPeerThreadCombinedState?) {
        assert(!self.disposed)
        return self.postbox!.setPeerThreadCombinedState(peerId: peerId, state: state)
    }
    
    public func setPeerPinnedThreads(peerId: PeerId, threadIds: [Int64]) {
        assert(!self.disposed)
        self.postbox!.setPeerPinnedThreads(peerId: peerId, threadIds: threadIds)
    }
    
    public func getPeerPinnedThreads(peerId: PeerId) -> [Int64] {
        assert(!self.disposed)
        return self.postbox!.messageHistoryThreadPinnedTable.get(peerId: peerId)
    }
    
    func addChatHidden(peerId: PeerId) -> Int {
        assert(!self.disposed)
        return self.postbox!.addChatHidden(peerId: peerId)
    }
    
    func removeChatHidden(peerId: PeerId, index: Int) {
        assert(!self.disposed)
        return self.postbox!.removeChatHidden(peerId: peerId, index: index)
    }
    
    public func getAllStorySubscriptions(key: PostboxStorySubscriptionsKey) -> (state: CodableEntry?, peerIds: [PeerId]) {
        assert(!self.disposed)
        return self.postbox!.getAllStorySubscriptions(key: key)
    }
    
    public func storySubscriptionsContains(key: PostboxStorySubscriptionsKey, peerId: PeerId) -> Bool {
        assert(!self.disposed)
        return self.postbox!.storySubscriptionsContains(key: key, peerId: peerId)
    }
    
    public func replaceAllStorySubscriptions(key: PostboxStorySubscriptionsKey, state: CodableEntry?, peerIds: [PeerId]) {
        assert(!self.disposed)
        self.postbox!.replaceAllStorySubscriptions(key: key, state: state, peerIds: peerIds)
    }
    
    public func getSubscriptionsStoriesState(key: PostboxStorySubscriptionsKey) -> CodableEntry? {
        assert(!self.disposed)
        return self.postbox!.getSubscriptionsStoriesState(key: key)
    }
    
    public func setSubscriptionsStoriesState(key: PostboxStorySubscriptionsKey, state: CodableEntry?) {
        assert(!self.disposed)
        self.postbox!.setSubscriptionsStoriesState(key: key, state: state)
    }
    
    public func getLocalStoryState() -> CodableEntry? {
        assert(!self.disposed)
        return self.postbox!.getLocalStoryState()
    }
    
    public func setLocalStoryState(state: CodableEntry?) {
        assert(!self.disposed)
        self.postbox!.setLocalStoryState(state: state)
    }
    
    public func getPeerStoryState(peerId: PeerId) -> StoredStoryPeerState? {
        assert(!self.disposed)
        return self.postbox!.getPeerStoryState(peerId: peerId)
    }
    
    public func setPeerStoryState(peerId: PeerId, state: StoredStoryPeerState?) {
        assert(!self.disposed)
        self.postbox!.setPeerStoryState(peerId: peerId, state: state)
    }
    
    public func setStoryItems(peerId: PeerId, items: [StoryItemsTableEntry]) {
        assert(!self.disposed)
        self.postbox!.setStoryItems(peerId: peerId, items: items)
    }
    
    public func setStoryItemsInexactMaxId(peerId: PeerId, id: Int32, hasLiveItems: Bool) {
        assert(!self.disposed)
        self.postbox!.setStoryItemsInexactMaxId(peerId: peerId, id: id, hasLiveItems: hasLiveItems)
    }
    
    public func clearStoryItemsInexactMaxId(peerId: PeerId) {
        assert(!self.disposed)
        self.postbox!.clearStoryItemsInexactMaxId(peerId: peerId)
    }
    
    public func getStoryItems(peerId: PeerId) -> [StoryItemsTableEntry] {
        return self.postbox!.getStoryItems(peerId: peerId)
    }
    
    public func setStory(id: StoryId, value: CodableEntry) {
        assert(!self.disposed)
        self.postbox!.setStory(id: id, value: value)
    }
    
    public func getStory(id: StoryId) -> CodableEntry? {
        return self.postbox!.getStory(id: id)
    }
    
    public func getExpiredStoryIds(belowTimestamp: Int32) -> [StoryId] {
        return self.postbox!.storyItemsTable.getExpiredIds(belowTimestamp: belowTimestamp)
    }
    
    public func getPeerStoryStats(peerId: PeerId) -> PeerStoryStats? {
        return fetchPeerStoryStats(postbox: self.postbox!, peerId: peerId)
    }
    
    public func searchSubPeers(peerId: PeerId, query: String, indexNameMapping: [PeerId: [PeerIndexNameRepresentation]]) -> [Peer] {
        let allThreads = self.postbox!.messageHistoryThreadIndexTable.getAll(peerId: peerId)
        var matchingPeers: [(Peer, MessageIndex)] = []
        for (threadId, index, _) in allThreads {
            if let peer = self.postbox!.peerTable.get(PeerId(threadId)) {
                if let mappings = indexNameMapping[peer.id] {
                    inner: for mapping in mappings {
                        if mapping.matchesByTokens(query) {
                            matchingPeers.append((peer, index))
                            break inner
                        }
                    }
                } else if peer.indexName.matchesByTokens(query) {
                    matchingPeers.append((peer, index))
                }
            }
        }
        return matchingPeers.sorted(by: { $0.1 > $1.1 }).map(\.0)
    }
    
    public func reindexSavedMessagesCustomTagsWithTagsIfNeeded(peerId: PeerId, threadId: Int64?, tag: MemoryBuffer) {
        assert(!self.disposed)
        self.postbox!.reindexSavedMessagesCustomTagsWithTagsIfNeeded(peerId: peerId, threadId: threadId, tag: tag)
    }
    
    /// Records that the live draft `id` at `location` ended at `timestamp` (server seconds): its author's message
    /// replaced it, or a stop ended it. The server can still deliver an update for it afterwards, dated no later than
    /// that; `isTypingDraftFinished` tells such an update from a new draft that reuses the id. Kept in memory for
    /// `finishedTypingDraftLifetime`.
    public func markTypingDraftFinished(location: PeerAndThreadId, id: Int64, timestamp: Int32) {
        assert(!self.disposed)
        self.postbox!.markTypingDraftFinished(location: location, id: id, timestamp: timestamp)
    }

    /// Whether an update of draft `id` dated `timestamp` belongs to a draft that has already ended.
    public func isTypingDraftFinished(location: PeerAndThreadId, id: Int64, timestamp: Int32) -> Bool {
        assert(!self.disposed)
        return self.postbox!.isTypingDraftFinished(location: location, id: id, timestamp: timestamp)
    }

    public func getCurrentTypingDraft(location: PeerAndThreadId) -> (id: Int64, stableId: UInt32, authorId: PeerId, timestamp: Int32, text: String, attributes: [MessageAttribute], isStopped: Bool)? {
        assert(!self.disposed)
        if let value = self.postbox!.currentTypingDrafts[location] {
            return (
                value.id,
                value.stableId,
                value.authorId,
                value.timestamp,
                value.text,
                value.attributes,
                value.isStopped
            )
        } else {
            return nil
        }
    }
    
    public func combineTypingDrafts(locations: Set<PeerAndThreadId>, update: (PeerAndThreadId, (id: Int64, namespace: MessageId.Namespace, threadId: Int64?, authorId: PeerId, timestamp: Int32, text: String, attributes: [MessageAttribute], isStopped: Bool)?) -> (id: Int64, namespace: MessageId.Namespace, threadId: Int64?, authorId: PeerId, timestamp: Int32, text: String, attributes: [MessageAttribute], isStopped: Bool)?) {
        assert(!self.disposed)
        self.postbox!.combineTypingDrafts(locations: locations, update: update)
    }
}

public enum PostboxResult {
    case upgrading(Float)
    case postbox(Postbox)
    case error
}

func debugSaveState(basePath: String, name: String) {
    let path = basePath + name
    let _ = try? FileManager.default.removeItem(atPath: path)
    do {
        try FileManager.default.copyItem(atPath: basePath, toPath: path)
    } catch (let e) {
        print("(Postbox debugSaveState: error \(e))")
    }
}

func debugRestoreState(basePath: String, name: String) {
    let path = basePath + name
    if FileManager.default.fileExists(atPath: path) {
        let _ = try? FileManager.default.removeItem(atPath: basePath)
        do {
            try FileManager.default.copyItem(atPath: path, toPath: basePath)
        } catch (let e) {
            print("(Postbox debugRestoreState: error \(e))")
        }
    } else {
        print("(Postbox debugRestoreState: path doesn't exist")
    }
}

func postboxMediaEncryptionKey(metadataTable: MetadataTable, valueBox: SqliteValueBox, canCreate: Bool) -> MediaBoxEncryptionKey? {
    if let key = metadataTable.mediaEncryptionKey() {
        return key
    }
    if !canCreate || !MediaBox.encryptsNewMediaByDefault {
        return nil
    }
    var keyBytes = Data(count: 32)
    keyBytes.withUnsafeMutableBytes { bytes -> Void in
        arc4random_buf(bytes.baseAddress!, 32)
    }
    let id = max(1, arc4random())
    guard let key = MediaBoxEncryptionKey(id: id, key: keyBytes) else {
        postboxLog("openPostbox: could not generate a media encryption key")
        return nil
    }
    valueBox.begin()
    metadataTable.setMediaEncryptionKey(key)
    valueBox.commit()
    guard let stored = metadataTable.mediaEncryptionKey(), stored == key else {
        postboxLog("openPostbox: the media encryption key did not persist")
        return nil
    }
    postboxLog("openPostbox: created the media encryption key \(key.id)")
    return stored
}

/// `indexRules`: which rules decide an anchored chat's holes and anchor at an out-of-order or in-order store (`PostboxIndexRules`).
/// The app's writing opens pass what TelegramCore's switch resolves, the proved Lean index's by default; this parameter's
/// default, `.swift`, is Postbox's own.
public func openPostbox(basePath: String, seedConfiguration: SeedConfiguration, encryptionParameters: ValueBoxEncryptionParameters, timestampForAbsoluteTimeBasedOperations: Int32, isMainProcess: Bool, isTemporary: Bool, isReadOnly: Bool, useCopy: Bool, useCaches: Bool, removeDatabaseOnError: Bool, indexRules: PostboxIndexRules = .swift) -> Signal<PostboxResult, NoError> {
    let queue = Postbox.sharedQueue
    return Signal { subscriber in
        queue.async {
            postboxLog("openPostbox, basePath: \(basePath), useCopy: \(useCopy)")

            let _ = try? FileManager.default.createDirectory(atPath: basePath, withIntermediateDirectories: true, attributes: nil)
            
            var tempDir: TempBoxDirectory?
            let dbBasePath: String
            if useCopy {
                let directory = TempBox.shared.tempDirectory()
                tempDir = directory
                
                let originalBasePath = basePath + "/db"
                if let originalFiles = try? FileManager.default.contentsOfDirectory(atPath: originalBasePath) {
                    do {
                        for fileName in originalFiles {
                            try FileManager.default.copyItem(atPath: originalBasePath + "/" + fileName, toPath: directory.path + "/" + fileName)
                        }
                    } catch let e {
                        postboxLog("openPostbox useCopy error: \(e)")
                        subscriber.putNext(.error)
                        return
                    }
                } else {
                    postboxLog("openPostbox, error1")
                    subscriber.putNext(.error)
                    return
                }
                dbBasePath = directory.path
            } else {
                dbBasePath = basePath + "/db"
            }

            #if DEBUG
            //debugSaveState(basePath: basePath + "/db", name: "previous2")
            //debugRestoreState(basePath: basePath + "/db", name: "previous2")
            #endif
            
            let startTime = CFAbsoluteTimeGetCurrent()

            postboxLog("openPostbox, initialize SqliteValueBox")
            
            guard var valueBox = SqliteValueBox(basePath: dbBasePath, queue: queue, isTemporary: isTemporary, isReadOnly: isReadOnly, useCaches: useCaches, removeDatabaseOnError: removeDatabaseOnError, encryptionParameters: encryptionParameters, upgradeProgress: { progress in
                postboxLog("openPostbox, SqliteValueBox upgrading progress \(progress)")
                subscriber.putNext(.upgrading(progress))
            }) else {
                postboxLog("openPostbox, SqliteValueBox open error")
                subscriber.putNext(.error)
                return
            }
            
            loop: while true {
                let metadataTable = MetadataTable(valueBox: valueBox, table: MetadataTable.tableSpec(0), useCaches: useCaches)
                
                let userVersion: Int32? = metadataTable.userVersion()
                let currentUserVersion: Int32 = 25

                postboxLog("openPostbox, current userVersion: \(String(describing: userVersion ?? nil))")
                
                if let userVersion = userVersion {
                    if userVersion != currentUserVersion {
                        if isTemporary {
                            postboxLog("openPostbox, isTemporary = true, not upgrading")
                            subscriber.putNext(.error)
                            return
                        } else {
                            if userVersion > currentUserVersion {
                                postboxLog("Version \(userVersion) is newer than supported")
                                assertionFailure("Version \(userVersion) is newer than supported")
                                valueBox.drop()
                                guard let updatedValueBox = SqliteValueBox(basePath: dbBasePath, queue: queue, isTemporary: isTemporary, isReadOnly: isReadOnly, useCaches: useCaches, removeDatabaseOnError: removeDatabaseOnError, encryptionParameters: encryptionParameters, upgradeProgress: { progress in
                                    subscriber.putNext(.upgrading(progress))
                                }) else {
                                    subscriber.putNext(.error)
                                    return
                                }
                                valueBox = updatedValueBox
                            } else {
                                if let operation = registeredUpgrades()[userVersion] {
                                    switch operation {
                                        case let .inplace(f):
                                            valueBox.begin()
                                            f(metadataTable, valueBox, { progress in
                                                subscriber.putNext(.upgrading(progress))
                                            })
                                            valueBox.commit()
                                        case let .standalone(f):
                                            let updatedPath = f(queue, basePath, valueBox, encryptionParameters, { progress in
                                                subscriber.putNext(.upgrading(progress))
                                            })
                                            if let updatedPath = updatedPath {
                                                valueBox.internalClose()
                                                let _ = try? FileManager.default.removeItem(atPath: dbBasePath)
                                                let _ = try? FileManager.default.moveItem(atPath: updatedPath, toPath: dbBasePath)
                                                guard let updatedValueBox = SqliteValueBox(basePath: dbBasePath, queue: queue, isTemporary: isTemporary, isReadOnly: isReadOnly, useCaches: useCaches, removeDatabaseOnError: removeDatabaseOnError, encryptionParameters: encryptionParameters, upgradeProgress: { progress in
                                                    subscriber.putNext(.upgrading(progress))
                                                }) else {
                                                    subscriber.putNext(.error)
                                                    return
                                                }
                                                valueBox = updatedValueBox
                                            }
                                    }
                                    continue loop
                                } else {
                                    assertionFailure("Couldn't find any upgrade for \(userVersion)")
                                    postboxLog("Couldn't find any upgrade for \(userVersion)")
                                    valueBox.drop()
                                    guard let updatedValueBox = SqliteValueBox(basePath: dbBasePath, queue: queue, isTemporary: isTemporary, isReadOnly: isReadOnly, useCaches: useCaches, removeDatabaseOnError: removeDatabaseOnError, encryptionParameters: encryptionParameters, upgradeProgress: { progress in
                                        subscriber.putNext(.upgrading(progress))
                                    }) else {
                                        subscriber.putNext(.error)
                                        return
                                    }
                                    valueBox = updatedValueBox
                                }
                            }
                        }
                    }
                } else {
                    metadataTable.setUserVersion(currentUserVersion)
                }
                
                let endTime = CFAbsoluteTimeGetCurrent()
                postboxLog("Postbox load took \((endTime - startTime) * 1000.0) ms")
                
                let mediaEncryptionKey = postboxMediaEncryptionKey(metadataTable: metadataTable, valueBox: valueBox, canCreate: isMainProcess && !isReadOnly && !isTemporary && !useCopy)
                
                subscriber.putNext(.postbox(Postbox(queue: queue, basePath: basePath, seedConfiguration: seedConfiguration, valueBox: valueBox, timestampForAbsoluteTimeBasedOperations: timestampForAbsoluteTimeBasedOperations, isMainProcess: isMainProcess, isTemporary: isTemporary, tempDir: tempDir, useCaches: useCaches, mediaEncryptionKey: mediaEncryptionKey, indexRules: indexRules)))

                postboxLog("openPostbox, putCompletion")

                subscriber.putCompletion()
                break
            }
        }
        
        return EmptyDisposable
    }
}

/// A held message's spaces before a store rewrites it in place (`PostboxImpl.retagHeldMessages`).
private struct HeldMessageSpaces {
    let threadId: Int64?
    let tags: MessageTags
    let customTags: [MemoryBuffer]
}

final class PostboxImpl {
    static let routineUnreadReindexDelay: Double = 2.0

    public let queue: Queue
    public let seedConfiguration: SeedConfiguration
    /// Opened by the main app, not an extension: only it runs the one-time counter conversion.
    let isMainProcess: Bool
    private let basePath: String
    let valueBox: SqliteValueBox
    private let tempDir: TempBoxDirectory?
    
    private let ipcNotificationsDisposable = MetaDisposable()
    
    private var transactionStateVersion: Int64 = 0
    /// Counted in `afterBegin`, where another process's commit is found.
    fileprivate var externalCommitSequence: Int64 = 0
    
    private var viewTracker: ViewTracker!
    private var nextViewId = 0
    
    private var currentUpdatedState: PostboxCoding?
    /// What `Transaction.afterCommit` asked to run once the current transaction has committed.
    private var currentAfterCommitActions: [() -> Void] = []
    private var currentOperationsByPeerId: [PeerId: [MessageHistoryOperation]] = [:]
    private var currentUpdatedChatListInclusions: [PeerId: PeerChatListInclusion] = [:]
    private var currentUnsentOperations: [IntermediateMessageHistoryUnsentOperation] = []
    private var currentUpdatedSynchronizeReadStateOperations: [PeerId: PeerReadStateSynchronizationOperation?] = [:]
    private var currentUpdatedGroupSummarySynchronizeOperations: [PeerGroupAndNamespace: Bool] = [:]
    private var currentUpdatedMedia: [MediaId: Media?] = [:]
    private var currentGlobalTagsOperations: [GlobalMessageHistoryTagsOperation] = []
    private var currentLocalTagsOperations: [IntermediateMessageHistoryLocalTagsOperation] = []
    
    var currentPeerHoleOperations: [MessageHistoryIndexHoleOperationKey: [MessageHistoryIndexHoleOperation]] = [:]
    var holeAdditions = PostboxHoleAdditions()
    private var currentUpdatedPeers: [PeerId: Peer] = [:]
    private var currentUpdatedPeerNotificationSettings: [PeerId: (PeerNotificationSettings?, PeerNotificationSettings)] = [:]
    private var currentUpdatedPeerNotificationBehaviorTimestamps: [PeerId: PeerNotificationSettingsBehaviorTimestamp] = [:]
    private var currentUpdatedCachedPeerData: [PeerId: (previous: CachedPeerData?, updated: CachedPeerData)] = [:]
    private var currentUpdatedPeerPresences: [PeerId: PeerPresence] = [:]
    private var currentUpdatedPeerChatListEmbeddedStates = Set<PeerId>()
    private var currentUpdatedTotalUnreadStates: [PeerGroupId: ChatListTotalUnreadState] = [:]
    private var currentUpdatedGroupTotalUnreadSummaries: [PeerGroupId: PeerGroupUnreadCountersCombinedSummary] = [:]
    private var currentPeerMergedOperationLogOperations: [PeerMergedOperationLogOperation] = []
    private var currentTimestampBasedMessageAttributesOperations: [TimestampBasedMessageAttributesOperation] = []
    private var currentPreferencesOperations: [PreferencesOperation] = []
    private var currentOrderedItemListOperations: [Int32: [OrderedItemListOperation]] = [:]
    private var currentItemCollectionItemsOperations: [ItemCollectionId: [ItemCollectionItemsOperation]] = [:]
    private var currentItemCollectionInfosOperations: [ItemCollectionInfosOperation] = []
    private var currentUpdatedPeerChatStates = Set<PeerId>()
    private var currentPendingMessageActionsOperations: [PendingMessageActionsOperation] = []
    private var currentUpdatedMessageActionsSummaries: [PendingMessageActionsSummaryKey: Int32] = [:]
    private var currentUpdatedMessageTagSummaries: [MessageHistoryTagsSummaryKey : MessageHistoryTagNamespaceSummary] = [:]
    private var currentInvalidateMessageTagSummaries: [InvalidatedMessageHistoryTagsSummaryEntryOperation] = []
    private var currentUpdatedPendingPeerNotificationSettings = Set<PeerId>()
    private var currentGroupIdsWithUpdatedReadStats = Set<PeerGroupId>()
    
    private var currentChatListOperations: [PeerGroupId: [ChatListOperation]] = [:]
    private var currentReplaceRemoteContactCount: Int32?
    private var currentReplacedContactPeerIds: Set<PeerId>?
    private var currentUpdatedMasterClientId: Int64?
    
    private var currentReplacedAdditionalChatListItems: [AdditionalChatListItem]?
    private var currentUpdatedNoticeEntryKeys = Set<NoticeEntryKey>()
    private var currentUpdatedCacheEntryKeys = Set<ItemCacheEntryId>()
    
    private var currentUpdatedPeerThreadCombinedStates = Set<PeerId>()
    private var currentUpdatedPinnedThreads = Set<PeerId>()
    
    private var currentHiddenChatIds: [PeerId: Bag<Void>] = [:]
    private var currentUpdatedHiddenPeerIds: Bool = false
    
    private var currentStoryGeneralStatesEvents: [StoryGeneralStatesTable.Event] = []
    private var currentStoryPeerStatesEvents: [StoryPeerStatesTable.Event] = []
    private var currentStorySubscriptionsEvents: [StorySubscriptionsTable.Event] = []
    private var currentStoryItemsEvents: [StoryItemsTable.Event] = []
    private var currentStoryTopItemEvents: [StoryTopItemsTable.Event] = []
    private var currentStoryEvents: [StoryTable.Event] = []
    
    struct TypingDraft: Equatable {
        var id: Int64
        var namespace: MessageId.Namespace
        var stableId: UInt32
        var stableVersion: UInt32
        var threadId: Int64?
        var authorId: PeerId
        var timestamp: Int32
        var text: String
        var attributes: [MessageAttribute]
        // A draft whose author has stopped composing. It stays on screen, but it no
        // longer gates outgoing messages (AllTypingDraftsView) and it never expires
        // (restartTypingDraftExpirationTimerIfNeeded / processTypingDraftExpirations).
        var isStopped: Bool
        var addedAtTimestamp: Double

        init(id: Int64, namespace: MessageId.Namespace, stableId: UInt32, stableVersion: UInt32, threadId: Int64?, authorId: PeerId, timestamp: Int32, text: String, attributes: [MessageAttribute], isStopped: Bool, addedAtTimestamp: Double) {
            self.id = id
            self.namespace = namespace
            self.stableId = stableId
            self.stableVersion = stableVersion
            self.threadId = threadId
            self.authorId = authorId
            self.timestamp = timestamp
            self.text = text
            self.attributes = attributes
            self.isStopped = isStopped
            self.addedAtTimestamp = addedAtTimestamp
        }
        
        static func ==(lhs: TypingDraft, rhs: TypingDraft) -> Bool {
            if lhs.id != rhs.id {
                return false
            }
            if lhs.stableId != rhs.stableId {
                return false
            }
            if lhs.stableVersion != rhs.stableVersion {
                return false
            }
            if lhs.threadId != rhs.threadId {
                return false
            }
            if lhs.authorId != rhs.authorId {
                return false
            }
            if lhs.timestamp != rhs.timestamp {
                return false
            }
            if lhs.text != rhs.text {
                return false
            }
            if lhs.isStopped != rhs.isStopped {
                return false
            }
            if lhs.attributes.count != rhs.attributes.count {
                return false
            }
            for i in 0 ..< lhs.attributes.count {
                let lhsEncoder = PostboxEncoder()
                lhs.attributes[i].encode(lhsEncoder)
                let rhsEncoder = PostboxEncoder()
                rhs.attributes[i].encode(rhsEncoder)
                if lhsEncoder.makeData() != rhsEncoder.makeData() {
                    return false
                }
            }
            return true
        }
    }
    
    struct TypingDraftUpdate {
        var value: TypingDraft?
    }
    
    fileprivate(set) var currentTypingDrafts: [PeerAndThreadId: TypingDraft] = [:]
    // Live drafts that have ended, by location: id -> when it ended (server seconds) and when that was recorded
    // (`CFAbsoluteTimeGetCurrent`). Longer than the 60 s a draft update stays acceptable for (`UpdateInterpreter+Typing`).
    private static let finishedTypingDraftLifetime: Double = 5.0 * 60.0
    private var finishedTypingDraftIds: [PeerAndThreadId: [Int64: (endedAt: Int32, recordedAt: Double)]] = [:]
    private var currentUpdatedTypingDrafts: [PeerAndThreadId: TypingDraftUpdate] = [:]
    private var nextTypingDraftExpirationTimestamp: Double?
    private var nextTypingDraftExpirationTimer: SwiftSignalKit.Timer?
    
    var hiddenChatIds: Set<PeerId> {
        if self.currentHiddenChatIds.isEmpty {
            return Set()
        } else {
            var result = Set<PeerId>()
            for (peerId, bag) in self.currentHiddenChatIds {
                if !bag.isEmpty {
                    result.insert(peerId)
                }
            }
            return result
        }
    }
    
    func isChatHidden(peerId: PeerId) -> Bool {
        if let bag = self.currentHiddenChatIds[peerId], !bag.isEmpty {
            return true
        } else {
            return false
        }
    }
    
    var hasHiddenChatIds: Bool {
        for (_, bag) in self.currentHiddenChatIds {
            if !bag.isEmpty {
                return true
            }
        }
        return false
    }
    
    private var currentNeedsReindexUnreadCounters: Bool = false
    
    private let statePipe: ValuePipe<PostboxCoding> = ValuePipe()
    private var masterClientId = Promise<Int64>()
    
    private var sessionClientId: Int64 = {
        var value: Int64 = 0
        arc4random_buf(&value, 8)
        return value
    }()
    
    private var nextUniqueId: UInt32 = 1
    func takeNextUniqueId() -> UInt32 {
        assert(self.queue.isCurrent())
        let value = self.nextUniqueId
        self.nextUniqueId += 1
        return value
    }
    
    let tables: [Table]
    private var memoryCacheTrim = MemoryCacheTrim(interval: 5 * 60)
    
    let metadataTable: MetadataTable
    let keychainTable: KeychainTable
    let peerTable: PeerTable
    let peerNotificationSettingsTable: PeerNotificationSettingsTable
    let pendingPeerNotificationSettingsIndexTable: PendingPeerNotificationSettingsIndexTable
    let peerNotificationSettingsBehaviorTable: PeerNotificationSettingsBehaviorTable
    let peerNotificationSettingsBehaviorIndexTable: PeerNotificationSettingsBehaviorIndexTable
    let cachedPeerDataTable: CachedPeerDataTable
    let peerPresenceTable: PeerPresenceTable
    let globalMessageIdsTable: GlobalMessageIdsTable
    let globallyUniqueMessageIdsTable: MessageGloballyUniqueIdTable
    let messageHistoryIndexTable: MessageHistoryIndexTable
    let messageHistoryTable: MessageHistoryTable
    /// Recent edits of messages, in memory only (RecentlyEditedMessages.swift).
    let recentlyEditedMessages = RecentlyEditedMessages()
    let chatListFolderChanges = ChatListFolderChanges()
    let pinnedItemsServerWrites = PinnedItemsServerWrites()
    let mediaTable: MessageMediaTable
    let chatListIndexTable: ChatListIndexTable
    let chatListTable: ChatListTable
    let additionalChatListItemsTable: AdditionalChatListItemsTable
    let messageHistoryMetadataTable: MessageHistoryMetadataTable
    let messageHistoryUnsentTable: MessageHistoryUnsentTable
    let messageHistoryFailedTable: MessageHistoryFailedTable
    let messageHistoryTagsTable: MessageHistoryTagsTable
    let messageHistoryThreadsTable: MessageHistoryThreadsTable
    let peerThreadCombinedStateTable: PeerThreadCombinedStateTable
    let peerThreadsSummaryTable: PeerThreadsSummaryTable
    let messageHistoryThreadTagsTable: MessageHistoryThreadTagsTable
    let messageHistoryThreadHoleIndexTable: MessageHistoryThreadHoleIndexTable
    let messageHistoryThreadReverseIndexTable: MessageHistoryThreadReverseIndexTable
    let messageHistoryThreadIndexTable: MessageHistoryThreadIndexTable
    let messageHistoryThreadPinnedTable: MessageHistoryThreadPinnedTable
    let globalMessageHistoryTagsTable: GlobalMessageHistoryTagsTable
    let localMessageHistoryTagsTable: LocalMessageHistoryTagsTable
    let peerChatStateTable: PeerChatStateTable
    let readStateTable: MessageHistoryReadStateTable
    let synchronizeReadStateTable: MessageHistorySynchronizeReadStateTable
    let synchronizeGroupMessageStatsTable: InvalidatedGroupMessageStatsTable
    let contactsTable: ContactTable
    let itemCollectionInfoTable: ItemCollectionInfoTable
    let itemCollectionItemTable: ItemCollectionItemTable
    let itemCollectionReverseIndexTable: ReverseIndexReferenceTable<ItemCollectionItemReverseIndexReference>
    let peerChatInterfaceStateTable: PeerChatInterfaceStateTable
    let peerChatThreadInterfaceStateTable: PeerChatThreadInterfaceStateTable
    let itemCacheMetaTable: ItemCacheMetaTable
    let itemCacheTable: ItemCacheTable
    let peerNameTokenIndexTable: ReverseIndexReferenceTable<PeerIdReverseIndexReference>
    let peerNameIndexTable: PeerNameIndexTable
    let reverseAssociatedPeerTable: ReverseAssociatedPeerTable
    let peerChatTopTaggedMessageIdsTable: PeerChatTopTaggedMessageIdsTable
    let peerOperationLogMetadataTable: PeerOperationLogMetadataTable
    let peerMergedOperationLogIndexTable: PeerMergedOperationLogIndexTable
    let peerOperationLogTable: PeerOperationLogTable
    let timestampBasedMessageAttributesTable: TimestampBasedMessageAttributesTable
    let timestampBasedMessageAttributesIndexTable: TimestampBasedMessageAttributesIndexTable
    let preferencesTable: PreferencesTable
    let orderedItemListTable: OrderedItemListTable
    let orderedItemListIndexTable: OrderedItemListIndexTable
    let textIndexTable: MessageHistoryTextIndexTable
    let unorderedItemListTable: UnorderedItemListTable
    let noticeTable: NoticeTable
    let messageHistoryTagsSummaryTable: MessageHistoryTagsSummaryTable
    let invalidatedMessageHistoryTagsSummaryTable: InvalidatedMessageHistoryTagsSummaryTable
    let messageCounterStatsTable: MessageCounterStatsTable
    let messageCounterIdsTable: MessageCounterIdsTable
    let messageCounterHolesTable: MessageCounterHolesTable
    let messageHistoryAnchorTable: MessageHistoryAnchorTable
    let messageCountersIndex: MessageCountersIndex
    let pendingMessageActionsTable: PendingMessageActionsTable
    let pendingMessageActionsMetadataTable: PendingMessageActionsMetadataTable
    let deviceContactImportInfoTable: DeviceContactImportInfoTable
    let messageHistoryHoleIndexTable: MessageHistoryHoleIndexTable
    let messageCustomTagIdTable: MessageCustomTagIdTable
    let messageCustomTagHoleIndexTable: MessageCustomTagHoleIndexTable
    let messageCustomTagWithTagHoleIndexTable: MessageCustomTagWithTagHoleIndexTable
    let messageCustomTagTable: MessageCustomTagTable
    let messageCustomTagWithTagTable: MessageCustomTagWithTagTable
    let groupMessageStatsTable: GroupMessageStatsTable
    let peerTimeoutPropertiesTable: PeerTimeoutPropertiesTable
    let storyGeneralStatesTable: StoryGeneralStatesTable
    let storyPeerStatesTable: StoryPeerStatesTable
    let storySubscriptionsTable: StorySubscriptionsTable
    let storyItemsTable: StoryItemsTable
    let storyTopItemsTable: StoryTopItemsTable
    let storyTable: StoryTable
    
    //temporary
    let peerRatingTable: RatingTable<PeerId>
    
    var installedMessageActionsByPeerId: [PeerId: Bag<([StoreMessage], Transaction) -> Void>] = [:]
    var installedStoreOrUpdateMessageActionsByPeerId: [PeerId: Bag<StoreOrUpdateMessageAction>] = [:]

    /// `Transaction.afterCommit`: runs `f` once the current transaction has committed (`internalTransaction`).
    fileprivate func addAfterCommitAction(_ f: @escaping () -> Void) {
        self.currentAfterCommitActions.append(f)
    }

    init(queue: Queue, basePath: String, seedConfiguration: SeedConfiguration, valueBox: SqliteValueBox, timestampForAbsoluteTimeBasedOperations: Int32, isMainProcess: Bool, isTemporary: Bool, tempDir: TempBoxDirectory?, useCaches: Bool, isInTransaction: Atomic<Bool>, indexRules: PostboxIndexRules = .swift, indexDecisionObserver: PostboxIndexDecisionObserver? = nil, indexCheckHooks: PostboxIndexCheckHooks = PostboxIndexCheckHooks()) {
        assert(queue.isCurrent())

        self.indexRules = indexRules
        self.indexDecisionObserver = indexDecisionObserver
        self.indexCheckHooks = indexCheckHooks

        let startTime = CFAbsoluteTimeGetCurrent()

        self.queue = queue
        self.basePath = basePath
        self.seedConfiguration = seedConfiguration
        self.isMainProcess = isMainProcess
        self.tempDir = tempDir

        self.valueBox = valueBox
        
        self.isInTransaction = isInTransaction
        
        self.metadataTable = MetadataTable(valueBox: self.valueBox, table: MetadataTable.tableSpec(0), useCaches: useCaches)
        
        self.keychainTable = KeychainTable(valueBox: self.valueBox, table: KeychainTable.tableSpec(1), useCaches: useCaches)
        self.reverseAssociatedPeerTable = ReverseAssociatedPeerTable(valueBox: self.valueBox, table:ReverseAssociatedPeerTable.tableSpec(40), useCaches: useCaches)
        self.peerTimeoutPropertiesTable = PeerTimeoutPropertiesTable(valueBox: self.valueBox, table: PeerTimeoutPropertiesTable.tableSpec(64), useCaches: useCaches)
        self.peerTable = PeerTable(valueBox: self.valueBox, table: PeerTable.tableSpec(2), useCaches: useCaches, reverseAssociatedTable: self.reverseAssociatedPeerTable, peerTimeoutPropertiesTable: self.peerTimeoutPropertiesTable)
        self.globalMessageIdsTable = GlobalMessageIdsTable(valueBox: self.valueBox, table: GlobalMessageIdsTable.tableSpec(3), useCaches: useCaches, seedConfiguration: seedConfiguration)
        self.globallyUniqueMessageIdsTable = MessageGloballyUniqueIdTable(valueBox: self.valueBox, table: MessageGloballyUniqueIdTable.tableSpec(32), useCaches: useCaches)
        self.messageHistoryMetadataTable = MessageHistoryMetadataTable(valueBox: self.valueBox, table: MessageHistoryMetadataTable.tableSpec(10), useCaches: useCaches)
        self.messageHistoryHoleIndexTable = MessageHistoryHoleIndexTable(valueBox: self.valueBox, table: MessageHistoryHoleIndexTable.tableSpec(56), useCaches: useCaches, metadataTable: self.messageHistoryMetadataTable, seedConfiguration: self.seedConfiguration)
        self.messageCustomTagIdTable = MessageCustomTagIdTable(valueBox: valueBox, table: MessageCustomTagIdTable.tableSpec(81), useCaches: useCaches, metadataTable: self.messageHistoryMetadataTable)
        self.messageCustomTagHoleIndexTable = MessageCustomTagHoleIndexTable(valueBox: valueBox, table: MessageCustomTagHoleIndexTable.tableSpec(82), useCaches: useCaches, seedConfiguration: seedConfiguration, metadataTable: self.messageHistoryMetadataTable, tagIdTable: self.messageCustomTagIdTable)
        self.messageCustomTagWithTagHoleIndexTable = MessageCustomTagWithTagHoleIndexTable(valueBox: valueBox, table: MessageCustomTagWithTagHoleIndexTable.tableSpec(84), useCaches: useCaches, seedConfiguration: seedConfiguration, metadataTable: self.messageHistoryMetadataTable, tagIdTable: self.messageCustomTagIdTable)
        self.messageCustomTagTable = MessageCustomTagTable(valueBox: valueBox, table: MessageCustomTagTable.tableSpec(83), useCaches: useCaches, messageCustomTagIdTable: self.messageCustomTagIdTable)
        self.messageHistoryUnsentTable = MessageHistoryUnsentTable(valueBox: self.valueBox, table: MessageHistoryUnsentTable.tableSpec(11), useCaches: useCaches)
        self.messageHistoryFailedTable = MessageHistoryFailedTable(valueBox: self.valueBox, table: MessageHistoryFailedTable.tableSpec(49), useCaches: useCaches)
        self.invalidatedMessageHistoryTagsSummaryTable = InvalidatedMessageHistoryTagsSummaryTable(valueBox: self.valueBox, table: InvalidatedMessageHistoryTagsSummaryTable.tableSpec(47), useCaches: useCaches)
        self.messageHistoryTagsSummaryTable = MessageHistoryTagsSummaryTable(valueBox: self.valueBox, table: MessageHistoryTagsSummaryTable.tableSpec(44), useCaches: useCaches, invalidateTable: self.invalidatedMessageHistoryTagsSummaryTable)
        self.messageCounterStatsTable = MessageCounterStatsTable(valueBox: self.valueBox, table: MessageCounterStatsTable.tableSpec(86), useCaches: useCaches)
        self.messageCounterIdsTable = MessageCounterIdsTable(valueBox: self.valueBox, table: MessageCounterIdsTable.tableSpec(87), useCaches: useCaches)
        self.messageCounterHolesTable = MessageCounterHolesTable(valueBox: self.valueBox, table: MessageCounterHolesTable.tableSpec(88), useCaches: useCaches)
        self.messageHistoryAnchorTable = MessageHistoryAnchorTable(valueBox: self.valueBox, table: MessageHistoryAnchorTable.tableSpec(89), useCaches: useCaches)
        self.messageCountersIndex = MessageCountersIndex(statsTable: self.messageCounterStatsTable, idsTable: self.messageCounterIdsTable, holesTable: self.messageCounterHolesTable)
        self.messageCustomTagWithTagTable = MessageCustomTagWithTagTable(valueBox: valueBox, table: MessageCustomTagWithTagTable.tableSpec(85), useCaches: useCaches, messageCustomTagIdTable: self.messageCustomTagIdTable, seedConfiguration: seedConfiguration, summaryTable: self.messageHistoryTagsSummaryTable)
        self.pendingMessageActionsMetadataTable = PendingMessageActionsMetadataTable(valueBox: self.valueBox, table: PendingMessageActionsMetadataTable.tableSpec(45), useCaches: useCaches)
        self.pendingMessageActionsTable = PendingMessageActionsTable(valueBox: self.valueBox, table: PendingMessageActionsTable.tableSpec(46), useCaches: useCaches, metadataTable: self.pendingMessageActionsMetadataTable)
        self.messageHistoryTagsTable = MessageHistoryTagsTable(valueBox: self.valueBox, table: MessageHistoryTagsTable.tableSpec(12), useCaches: useCaches, seedConfiguration: self.seedConfiguration, summaryTable: self.messageHistoryTagsSummaryTable)
        self.messageHistoryThreadsTable = MessageHistoryThreadsTable(valueBox: self.valueBox, table: MessageHistoryThreadsTable.tableSpec(62), useCaches: useCaches)
        self.peerThreadCombinedStateTable = PeerThreadCombinedStateTable(valueBox: self.valueBox, table: PeerThreadCombinedStateTable.tableSpec(77), useCaches: useCaches)
        self.peerThreadsSummaryTable = PeerThreadsSummaryTable(valueBox: self.valueBox, table: PeerThreadsSummaryTable.tableSpec(75), useCaches: useCaches, seedConfiguration: self.seedConfiguration)
        self.messageHistoryThreadTagsTable = MessageHistoryThreadTagsTable(valueBox: self.valueBox, table: MessageHistoryThreadTagsTable.tableSpec(71), useCaches: useCaches, seedConfiguration: self.seedConfiguration, summaryTable: self.messageHistoryTagsSummaryTable)
        self.messageHistoryThreadHoleIndexTable = MessageHistoryThreadHoleIndexTable(valueBox: self.valueBox, table: MessageHistoryThreadHoleIndexTable.tableSpec(63), useCaches: useCaches, metadataTable: self.messageHistoryMetadataTable, seedConfiguration: self.seedConfiguration)
        self.messageHistoryThreadReverseIndexTable = MessageHistoryThreadReverseIndexTable(valueBox: self.valueBox, table: MessageHistoryThreadReverseIndexTable.tableSpec(72), useCaches: useCaches)
        self.messageHistoryThreadIndexTable = MessageHistoryThreadIndexTable(valueBox: self.valueBox, table: MessageHistoryThreadIndexTable.tableSpec(73), reverseIndexTable: self.messageHistoryThreadReverseIndexTable, seedConfiguration: seedConfiguration, useCaches: useCaches)
        self.messageHistoryThreadPinnedTable = MessageHistoryThreadPinnedTable(valueBox: self.valueBox, table: MessageHistoryThreadPinnedTable.tableSpec(76), useCaches: useCaches)
        self.globalMessageHistoryTagsTable = GlobalMessageHistoryTagsTable(valueBox: self.valueBox, table: GlobalMessageHistoryTagsTable.tableSpec(39), useCaches: useCaches)
        self.localMessageHistoryTagsTable = LocalMessageHistoryTagsTable(valueBox: self.valueBox, table: GlobalMessageHistoryTagsTable.tableSpec(52), useCaches: useCaches)
        self.messageHistoryIndexTable = MessageHistoryIndexTable(valueBox: self.valueBox, table: MessageHistoryIndexTable.tableSpec(4), useCaches: useCaches, messageHistoryHoleIndexTable: self.messageHistoryHoleIndexTable, globalMessageIdsTable: self.globalMessageIdsTable, metadataTable: self.messageHistoryMetadataTable, seedConfiguration: self.seedConfiguration)
        self.mediaTable = MessageMediaTable(valueBox: self.valueBox, table: MessageMediaTable.tableSpec(6), useCaches: useCaches)
        self.readStateTable = MessageHistoryReadStateTable(valueBox: self.valueBox, table: MessageHistoryReadStateTable.tableSpec(14), useCaches: useCaches, seedConfiguration: seedConfiguration)
        self.synchronizeReadStateTable = MessageHistorySynchronizeReadStateTable(valueBox: self.valueBox, table: MessageHistorySynchronizeReadStateTable.tableSpec(15), useCaches: useCaches)
        self.synchronizeGroupMessageStatsTable = InvalidatedGroupMessageStatsTable(valueBox: self.valueBox, table: InvalidatedGroupMessageStatsTable.tableSpec(59), useCaches: useCaches)
        self.timestampBasedMessageAttributesIndexTable = TimestampBasedMessageAttributesIndexTable(valueBox: self.valueBox, table: TimestampBasedMessageAttributesTable.tableSpec(33), useCaches: useCaches)
        self.timestampBasedMessageAttributesTable = TimestampBasedMessageAttributesTable(valueBox: self.valueBox, table: TimestampBasedMessageAttributesTable.tableSpec(34), useCaches: useCaches, indexTable: self.timestampBasedMessageAttributesIndexTable)
        self.textIndexTable = MessageHistoryTextIndexTable(valueBox: self.valueBox, table: MessageHistoryTextIndexTable.tableSpec(41))
        self.additionalChatListItemsTable = AdditionalChatListItemsTable(valueBox: self.valueBox, table: AdditionalChatListItemsTable.tableSpec(55), useCaches: useCaches)
        self.messageHistoryTable = MessageHistoryTable(valueBox: self.valueBox, table: MessageHistoryTable.tableSpec(7), useCaches: useCaches, seedConfiguration: seedConfiguration, messageHistoryIndexTable: self.messageHistoryIndexTable, messageHistoryHoleIndexTable: self.messageHistoryHoleIndexTable, messageMediaTable: self.mediaTable, historyMetadataTable: self.messageHistoryMetadataTable, globallyUniqueMessageIdsTable: self.globallyUniqueMessageIdsTable, unsentTable: self.messageHistoryUnsentTable, failedTable: self.messageHistoryFailedTable, tagsTable: self.messageHistoryTagsTable, threadsTable: self.messageHistoryThreadsTable, threadTagsTable: self.messageHistoryThreadTagsTable, customTagTable: self.messageCustomTagTable, customTagWithTagTable: self.messageCustomTagWithTagTable, globalTagsTable: self.globalMessageHistoryTagsTable, localTagsTable: self.localMessageHistoryTagsTable, timeBasedAttributesTable: self.timestampBasedMessageAttributesTable, readStateTable: self.readStateTable, synchronizeReadStateTable: self.synchronizeReadStateTable, textIndexTable: self.textIndexTable, summaryTable: self.messageHistoryTagsSummaryTable, pendingActionsTable: self.pendingMessageActionsTable, countersIndex: self.messageCountersIndex)
        self.peerChatStateTable = PeerChatStateTable(valueBox: self.valueBox, table: PeerChatStateTable.tableSpec(13), useCaches: useCaches)
        self.peerNameTokenIndexTable = ReverseIndexReferenceTable<PeerIdReverseIndexReference>(valueBox: self.valueBox, table: ReverseIndexReferenceTable<PeerIdReverseIndexReference>.tableSpec(26), useCaches: useCaches)
        self.peerNameIndexTable = PeerNameIndexTable(valueBox: self.valueBox, table: PeerNameIndexTable.tableSpec(27), useCaches: useCaches, peerTable: self.peerTable, peerNameTokenIndexTable: self.peerNameTokenIndexTable)
        self.contactsTable = ContactTable(valueBox: self.valueBox, table: ContactTable.tableSpec(16), useCaches: useCaches, peerNameIndexTable: self.peerNameIndexTable)
        self.peerRatingTable = RatingTable<PeerId>(valueBox: self.valueBox, table: RatingTable<PeerId>.tableSpec(17), useCaches: useCaches)
        self.cachedPeerDataTable = CachedPeerDataTable(valueBox: self.valueBox, table: CachedPeerDataTable.tableSpec(18), useCaches: useCaches)
        self.pendingPeerNotificationSettingsIndexTable = PendingPeerNotificationSettingsIndexTable(valueBox: self.valueBox, table: PendingPeerNotificationSettingsIndexTable.tableSpec(48), useCaches: useCaches)
        self.peerNotificationSettingsBehaviorIndexTable = PeerNotificationSettingsBehaviorIndexTable(valueBox: self.valueBox, table: PeerNotificationSettingsBehaviorIndexTable.tableSpec(60), useCaches: useCaches)
        self.peerNotificationSettingsBehaviorTable = PeerNotificationSettingsBehaviorTable(valueBox: self.valueBox, table: PeerNotificationSettingsBehaviorTable.tableSpec(61), useCaches: useCaches, indexTable: self.peerNotificationSettingsBehaviorIndexTable)
        self.peerNotificationSettingsTable = PeerNotificationSettingsTable(valueBox: self.valueBox, table: PeerNotificationSettingsTable.tableSpec(19), useCaches: useCaches, pendingIndexTable: self.pendingPeerNotificationSettingsIndexTable, behaviorTable: self.peerNotificationSettingsBehaviorTable)
        self.peerPresenceTable = PeerPresenceTable(valueBox: self.valueBox, table: PeerPresenceTable.tableSpec(20), useCaches: useCaches)
        self.itemCollectionInfoTable = ItemCollectionInfoTable(valueBox: self.valueBox, table: ItemCollectionInfoTable.tableSpec(21), useCaches: useCaches)
        self.itemCollectionReverseIndexTable = ReverseIndexReferenceTable<ItemCollectionItemReverseIndexReference>(valueBox: self.valueBox, table: ReverseIndexReferenceTable<ItemCollectionItemReverseIndexReference>.tableSpec(36), useCaches: useCaches)
        self.itemCollectionItemTable = ItemCollectionItemTable(valueBox: self.valueBox, table: ItemCollectionItemTable.tableSpec(22), useCaches: useCaches, reverseIndexTable: self.itemCollectionReverseIndexTable)
        self.peerChatInterfaceStateTable = PeerChatInterfaceStateTable(valueBox: self.valueBox, table: PeerChatInterfaceStateTable.tableSpec(67), useCaches: useCaches)
        self.peerChatThreadInterfaceStateTable = PeerChatThreadInterfaceStateTable(valueBox: self.valueBox, table: PeerChatThreadInterfaceStateTable.tableSpec(68), useCaches: useCaches)
        self.itemCacheMetaTable = ItemCacheMetaTable(valueBox: self.valueBox, table: ItemCacheMetaTable.tableSpec(24), useCaches: useCaches)
        self.itemCacheTable = ItemCacheTable(valueBox: self.valueBox, table: ItemCacheTable.tableSpec(25), useCaches: useCaches)
        self.chatListIndexTable = ChatListIndexTable(valueBox: self.valueBox, table: ChatListIndexTable.tableSpec(8), useCaches: useCaches, peerNameIndexTable: self.peerNameIndexTable, metadataTable: self.messageHistoryMetadataTable, readStateTable: self.readStateTable, notificationSettingsTable: self.peerNotificationSettingsTable)
        self.chatListTable = ChatListTable(valueBox: self.valueBox, table: ChatListTable.tableSpec(9), useCaches: useCaches, indexTable: self.chatListIndexTable, metadataTable: self.messageHistoryMetadataTable, seedConfiguration: self.seedConfiguration)
        self.peerChatTopTaggedMessageIdsTable = PeerChatTopTaggedMessageIdsTable(valueBox: self.valueBox, table: PeerChatTopTaggedMessageIdsTable.tableSpec(28), useCaches: useCaches)
        self.peerOperationLogMetadataTable = PeerOperationLogMetadataTable(valueBox: self.valueBox, table: PeerOperationLogMetadataTable.tableSpec(29), useCaches: useCaches)
        self.peerMergedOperationLogIndexTable = PeerMergedOperationLogIndexTable(valueBox: self.valueBox, table: PeerMergedOperationLogIndexTable.tableSpec(30), useCaches: useCaches, metadataTable: self.peerOperationLogMetadataTable)
        self.peerOperationLogTable = PeerOperationLogTable(valueBox: self.valueBox, table: PeerOperationLogTable.tableSpec(31), useCaches: useCaches, metadataTable: self.peerOperationLogMetadataTable, mergedIndexTable: self.peerMergedOperationLogIndexTable)
        self.preferencesTable = PreferencesTable(valueBox: self.valueBox, table: PreferencesTable.tableSpec(35), useCaches: useCaches)
        self.orderedItemListIndexTable = OrderedItemListIndexTable(valueBox: self.valueBox, table: OrderedItemListIndexTable.tableSpec(37), useCaches: useCaches)
        self.orderedItemListTable = OrderedItemListTable(valueBox: self.valueBox, table: OrderedItemListTable.tableSpec(38), useCaches: useCaches, indexTable: self.orderedItemListIndexTable)
        self.unorderedItemListTable = UnorderedItemListTable(valueBox: self.valueBox, table: UnorderedItemListTable.tableSpec(42), useCaches: useCaches)
        self.noticeTable = NoticeTable(valueBox: self.valueBox, table: NoticeTable.tableSpec(43), useCaches: useCaches)
        self.deviceContactImportInfoTable = DeviceContactImportInfoTable(valueBox: self.valueBox, table: DeviceContactImportInfoTable.tableSpec(54), useCaches: useCaches)
        self.groupMessageStatsTable = GroupMessageStatsTable(valueBox: self.valueBox, table: GroupMessageStatsTable.tableSpec(58), useCaches: useCaches)
        
        self.storyGeneralStatesTable = StoryGeneralStatesTable(valueBox: self.valueBox, table: StoryGeneralStatesTable.tableSpec(65), useCaches: useCaches)
        self.storyPeerStatesTable = StoryPeerStatesTable(valueBox: self.valueBox, table: StoryPeerStatesTable.tableSpec(79), useCaches: useCaches)
        
        self.storySubscriptionsTable = StorySubscriptionsTable(valueBox: self.valueBox, table: StorySubscriptionsTable.tableSpec(78), useCaches: useCaches)
        self.storyItemsTable = StoryItemsTable(valueBox: self.valueBox, table: StoryItemsTable.tableSpec(69), useCaches: useCaches)
        self.storyTopItemsTable = StoryTopItemsTable(valueBox: self.valueBox, table: StoryTopItemsTable.tableSpec(80), useCaches: useCaches)
        self.storyTable = StoryTable(valueBox: self.valueBox, table: StoryTable.tableSpec(70), useCaches: useCaches)
        
        var tables: [Table] = []
        tables.append(self.metadataTable)
        tables.append(self.keychainTable)
        tables.append(self.peerTable)
        tables.append(self.globalMessageIdsTable)
        tables.append(self.globallyUniqueMessageIdsTable)
        tables.append(self.messageHistoryMetadataTable)
        tables.append(self.messageHistoryUnsentTable)
        tables.append(self.messageHistoryFailedTable)
        tables.append(self.messageHistoryTagsTable)
        tables.append(self.messageHistoryThreadsTable)
        tables.append(self.peerThreadCombinedStateTable)
        tables.append(self.peerThreadsSummaryTable)
        tables.append(self.messageHistoryThreadTagsTable)
        tables.append(self.messageHistoryThreadHoleIndexTable)
        tables.append(self.messageHistoryThreadReverseIndexTable)
        tables.append(self.messageHistoryThreadIndexTable)
        tables.append(self.messageHistoryThreadPinnedTable)
        tables.append(self.globalMessageHistoryTagsTable)
        tables.append(self.localMessageHistoryTagsTable)
        tables.append(self.messageHistoryIndexTable)
        tables.append(self.mediaTable)
        tables.append(self.readStateTable)
        tables.append(self.synchronizeReadStateTable)
        tables.append(self.synchronizeGroupMessageStatsTable)
        tables.append(self.messageHistoryTable)
        tables.append(self.chatListIndexTable)
        tables.append(self.chatListTable)
        tables.append(self.additionalChatListItemsTable)
        tables.append(self.peerChatStateTable)
        tables.append(self.contactsTable)
        tables.append(self.peerRatingTable)
        tables.append(self.peerNotificationSettingsTable)
        tables.append(self.peerNotificationSettingsBehaviorIndexTable)
        tables.append(self.peerNotificationSettingsBehaviorTable)
        tables.append(self.cachedPeerDataTable)
        tables.append(self.peerPresenceTable)
        tables.append(self.itemCollectionInfoTable)
        tables.append(self.itemCollectionItemTable)
        tables.append(self.itemCollectionReverseIndexTable)
        tables.append(self.peerChatInterfaceStateTable)
        tables.append(self.peerChatThreadInterfaceStateTable)
        tables.append(self.itemCacheMetaTable)
        tables.append(self.itemCacheTable)
        tables.append(self.peerNameIndexTable)
        tables.append(self.reverseAssociatedPeerTable)
        tables.append(self.peerNameTokenIndexTable)
        tables.append(self.peerChatTopTaggedMessageIdsTable)
        tables.append(self.peerOperationLogMetadataTable)
        tables.append(self.peerMergedOperationLogIndexTable)
        tables.append(self.peerOperationLogTable)
        tables.append(self.timestampBasedMessageAttributesTable)
        tables.append(self.timestampBasedMessageAttributesIndexTable)
        tables.append(self.preferencesTable)
        tables.append(self.orderedItemListTable)
        tables.append(self.orderedItemListIndexTable)
        tables.append(self.unorderedItemListTable)
        tables.append(self.noticeTable)
        tables.append(self.messageHistoryTagsSummaryTable)
        tables.append(self.invalidatedMessageHistoryTagsSummaryTable)
        tables.append(self.messageCounterStatsTable)
        tables.append(self.messageCounterIdsTable)
        tables.append(self.messageCounterHolesTable)
        tables.append(self.messageHistoryAnchorTable)
        tables.append(self.pendingMessageActionsTable)
        tables.append(self.pendingMessageActionsMetadataTable)
        tables.append(self.deviceContactImportInfoTable)
        tables.append(self.messageHistoryHoleIndexTable)
        tables.append(self.messageCustomTagIdTable)
        tables.append(self.messageCustomTagHoleIndexTable)
        tables.append(self.messageCustomTagWithTagHoleIndexTable)
        tables.append(self.messageCustomTagTable)
        tables.append(self.messageCustomTagWithTagTable)
        tables.append(self.groupMessageStatsTable)
        tables.append(self.peerTimeoutPropertiesTable)
        tables.append(self.storyGeneralStatesTable)
        tables.append(self.storyPeerStatesTable)
        tables.append(self.storySubscriptionsTable)
        tables.append(self.storyItemsTable)
        tables.append(self.storyTopItemsTable)
        tables.append(self.storyTable)
        
        self.tables = tables
        
        self.transactionStateVersion = self.metadataTable.transactionStateVersion()
        
        self.viewTracker = ViewTracker(
            queue: self.queue,
            unsentMessageIds: self.messageHistoryUnsentTable.get(),
            synchronizePeerReadStateOperations: self.synchronizeReadStateTable.get(getCombinedPeerReadState: { peerId in
                return self.readStateTable.getCombinedState(peerId)
            })
        )
        
        postboxLog("(Postbox initialization took \((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0) ms")
        
        let _ = self.transaction({ transaction -> Void in
            convertLegacyMessageCountersIfNeeded(postbox: self, transaction: transaction)

            let reindexUnreadVersion: Int32 = 2
            if self.messageHistoryMetadataTable.getShouldReindexUnreadCountsState() != reindexUnreadVersion {
                self.messageHistoryMetadataTable.setShouldReindexUnreadCounts(value: true)
                self.messageHistoryMetadataTable.setShouldReindexUnreadCountsState(value: reindexUnreadVersion)
            }
            let reindexRequired = self.messageHistoryMetadataTable.shouldReindexUnreadCounts()
            //#if DEBUG
            if !isTemporary && useCaches {
                self.messageHistoryMetadataTable.setShouldReindexUnreadCounts(value: true)
            }
            //#endif

            if !isTemporary && useCaches && !reindexRequired {
                // The transaction closure holds self strongly; the deferred reindex must not.
                self.queue.after(PostboxImpl.routineUnreadReindexDelay, { [weak self = self] in
                    guard let self else {
                        return
                    }
                    let _ = self.transaction({ transaction -> Void in
                        guard self.messageHistoryMetadataTable.shouldReindexUnreadCounts() else {
                            return
                        }
                        let startTime = CFAbsoluteTimeGetCurrent()
                        transaction.reindexUnreadCounters()
                        postboxLog("reindexUnreadCounts (deferred) took \(CFAbsoluteTimeGetCurrent() - startTime)")
                        self.messageHistoryMetadataTable.setShouldReindexUnreadCounts(value: false)
                    }).start()
                })
            } else if !isTemporary && useCaches && self.messageHistoryMetadataTable.shouldReindexUnreadCounts() {
                self.groupMessageStatsTable.removeAll()
                let startTime = CFAbsoluteTimeGetCurrent()
                let (totalStates, summaries) = self.chatListIndexTable.debugReindexUnreadCounts(postbox: self, currentTransaction: transaction)
                
                self.messageHistoryMetadataTable.removeAllTotalUnreadStates()
                for (groupId, state) in totalStates {
                    self.messageHistoryMetadataTable.setTotalUnreadState(groupId: groupId, state: state)
                }
                for (groupId, summary) in summaries {
                    self.groupMessageStatsTable.set(groupId: groupId, summary: summary)
                }
                postboxLog("reindexUnreadCounts took \(CFAbsoluteTimeGetCurrent() - startTime)")
                self.messageHistoryMetadataTable.setShouldReindexUnreadCounts(value: false)
            }
            
            if !isTemporary {
                for id in self.messageHistoryUnsentTable.get() {
                    transaction.updateMessage(id, update: { message in
                        if !message.flags.contains(.Failed) {
                            for media in message.media {
                                if media.preventsAutomaticMessageSendingFailure() {
                                    return .skip
                                }
                            }

                            if Int64(message.timestamp) + 60 * 10 > Int64(timestampForAbsoluteTimeBasedOperations) {
                                return .skip
                            }
                            var flags = StoreMessageFlags(message.flags)
                            flags.remove(.Unsent)
                            flags.remove(.Sending)
                            flags.insert(.Failed)
                            var storeForwardInfo: StoreMessageForwardInfo?
                            if let forwardInfo = message.forwardInfo {
                                storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
                            }
                            return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: storeForwardInfo, authorId: message.author?.id, text: message.text, attributes: message.attributes, media: message.media))
                        } else {
                            return .skip
                        }
                    })
                }
            }
        }).start()
    }
    
    deinit {
        self.nextTypingDraftExpirationTimer?.invalidate()
        if let tempDir = self.tempDir {
            TempBox.shared.dispose(tempDir)
        }
    }
    
    private func takeNextViewId() -> Int {
        let nextId = self.nextViewId
        self.nextViewId += 1
        return nextId
    }
    
    fileprivate func setState(_ state: PostboxCoding) {
        self.currentUpdatedState = state
        self.metadataTable.setState(state)
    }
    
    fileprivate func getState() -> PostboxCoding? {
        return self.metadataTable.state()
    }
    
    public func keychainEntryForKey(_ key: String) -> Data? {
        precondition(self.queue.isCurrent())
        
        return self.keychainTable.get(key)
    }
    
    private var keychainOperationsDisposable = DisposableSet()
    
    public func setKeychainEntryForKey(_ key: String, value: Data) {
        let metaDisposable = MetaDisposable()
        self.keychainOperationsDisposable.add(metaDisposable)
        
        let disposable = (self.transaction({ transaction -> Void in
            self.keychainTable.set(key, value: value)
        }) |> afterDisposed { [weak self, weak metaDisposable] in
            if let strongSelf = self, let metaDisposable = metaDisposable {
                strongSelf.keychainOperationsDisposable.remove(metaDisposable)
            }
        }).start()
        metaDisposable.set(disposable)
    }
    
    public func removeKeychainEntryForKey(_ key: String) {
        let metaDisposable = MetaDisposable()
        self.keychainOperationsDisposable.add(metaDisposable)
        
        let disposable = (self.transaction({ transaction -> Void in
            self.keychainTable.remove(key)
        }) |> afterDisposed { [weak self, weak metaDisposable] in
            if let strongSelf = self, let metaDisposable = metaDisposable {
                strongSelf.keychainOperationsDisposable.remove(metaDisposable)
            }
        }).start()
        metaDisposable.set(disposable)
    }
    
    fileprivate func addMessages(transaction: Transaction, messages: [StoreMessage], location: AddMessagesLocation) -> [Int64: MessageId] {
        // R2 holes below each new message only: one already stored is where it was, its spaces as they were. Each
        // anchored chat's anchor is read before its batch is stored, so a first read's initial anchor (the seed's hook)
        // sees the store as it was and a first store above the history never takes itself as the anchor. The derived
        // anchor catches up first: a message that took its id in place (the account's own send, `updateMessage`) moves
        // none, and the store would hole below itself over it.
        // Under `PostboxIndexRules.lean` an anchored chat's store is decided by the proved Lean index
        // (`ProvedIndexRules.swift`): the anchor is read as its seed left it, the derived anchor's raise is the decision's,
        // which reads the newest stored id before the rows. Under `.checked` Postbox's Swift stores, and the Lean decision,
        // from the view `.lean` reads, is checked against it (`ProvedIndexCheck.swift`): the raise before the rows is the
        // store's, part of its check.
        let decidesByLeanIndex = self.decidesByLeanIndex
        let checksIndexRules = self.checksIndexRules && self.indexCheckDepth == 0
        var preexisting = Set<MessageId>()
        // A held message's spaces before the batch rewrites it in place, for its retag's holes (`retagHeldMessages`).
        var heldBefore: [MessageId: HeldMessageSpaces] = [:]
        var anchorsBefore: [PeerIdAndNamespace: MessageHistoryAnchor] = [:]
        // The newest stored id before the batch's rows, for the Lean index's view.
        var newestBefore: [PeerIdAndNamespace: MessageId.Id] = [:]
        // A fill's own space's newest stored id before its page is stored (`.Fill`'s floor in that space).
        var fillSpaceNewestBefore: [PeerIdAndNamespace: MessageId.Id] = [:]
        // Under `.checked`, the anchor and a fill's floor as the Lean index's view reads them (before the raise).
        var leanAnchorsBefore: [PeerIdAndNamespace: MessageHistoryAnchor] = [:]
        var leanFillSpaceNewestBefore: [PeerIdAndNamespace: MessageId.Id] = [:]
        // Exact above the floor `holeFillSpaceBelowPage` takes it with: the anchor and a thread's mark.
        func fillSpaceNewest(_ id: MessageId, anchor: MessageHistoryAnchor?) -> MessageId.Id? {
            guard case let .Fill(space, threadId, _) = location else {
                return nil
            }
            var floor: MessageId.Id = 0
            if case let .id(a)? = anchor {
                floor = a
            }
            if let threadId, case .everywhere = space, let mark = self.messageHistoryMetadataTable.threadFillMark(peerId: id.peerId, threadId: threadId, namespace: id.namespace), mark < Int32.max {
                floor = max(floor, mark)
            }
            return self.newestStoredId(peerId: id.peerId, namespace: id.namespace, space: space, threadId: threadId, floor: floor)
        }
        for message in messages {
            if case let .Id(id) = message.id, self.keepsMessageHistoryAnchor(peerId: id.peerId, namespace: id.namespace) {
                let key = PeerIdAndNamespace(peerId: id.peerId, namespace: id.namespace)
                if anchorsBefore[key] == nil {
                    let _ = self.messageHistoryAnchor(transaction: transaction, peerId: id.peerId, namespace: id.namespace)
                    if checksIndexRules {
                        let anchor = self.messageHistoryAnchor(transaction: transaction, peerId: id.peerId, namespace: id.namespace) ?? MessageHistoryAnchor.none
                        leanAnchorsBefore[key] = anchor
                        leanFillSpaceNewestBefore[key] = fillSpaceNewest(id, anchor: anchor)
                    }
                    if !decidesByLeanIndex {
                        self.raiseMessageHistoryAnchorBySwift(peerId: id.peerId, namespace: id.namespace)
                    }
                    anchorsBefore[key] = self.messageHistoryAnchor(transaction: transaction, peerId: id.peerId, namespace: id.namespace) ?? MessageHistoryAnchor.none
                    if decidesByLeanIndex || checksIndexRules, let newest = self.getTopPeerMessageIndex(peerId: id.peerId, namespace: id.namespace)?.id.id {
                        newestBefore[key] = newest
                    }
                    fillSpaceNewestBefore[key] = fillSpaceNewest(id, anchor: anchorsBefore[key])
                }
                if self.messageHistoryIndexTable.exists(id) {
                    preexisting.insert(id)
                    if heldBefore[id] == nil, self.mayJoinASpace(message), let index = self.messageHistoryIndexTable.getIndex(id), let held = self.messageHistoryTable.getMessage(index) {
                        heldBefore[id] = HeldMessageSpaces(threadId: held.threadId, tags: held.tags, customTags: held.customTags)
                    }
                }
            }
        }
        var addedMessagesByPeerId: [PeerId: [StoreMessage]] = [:]
        let addResult = self.messageHistoryTable.addMessages(messages: messages, operationsByPeerId: &self.currentOperationsByPeerId, updatedMedia: &self.currentUpdatedMedia, unsentMessageOperations: &currentUnsentOperations, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations, globalTagsOperations: &self.currentGlobalTagsOperations, pendingActionsOperations: &self.currentPendingMessageActionsOperations, updatedMessageActionsSummaries: &self.currentUpdatedMessageActionsSummaries, updatedMessageTagSummaries: &self.currentUpdatedMessageTagSummaries, invalidateMessageTagSummaries: &self.currentInvalidateMessageTagSummaries, localTagsOperations: &self.currentLocalTagsOperations, timestampBasedMessageAttributesOperations: &self.currentTimestampBasedMessageAttributesOperations, processMessages: { messagesByPeerId in
            addedMessagesByPeerId = messagesByPeerId
        })
        
        for (peerId, peerMessages) in addedMessagesByPeerId {
            var messagesByNamespace: [MessageId.Namespace: [StoreMessage]] = [:]
            for message in peerMessages {
                if case let .Id(id) = message.id {
                    messagesByNamespace[id.namespace, default: []].append(message)
                }
            }
            for (namespace, namespaceMessages) in messagesByNamespace {
                if self.keepsMessageHistoryAnchor(peerId: peerId, namespace: namespace) {
                    let key = PeerIdAndNamespace(peerId: peerId, namespace: namespace)
                    if decidesByLeanIndex {
                        self.storeThroughLeanIndex(peerId: peerId, namespace: namespace, anchor: anchorsBefore[key] ?? MessageHistoryAnchor.none, newest: newestBefore[key], messages: namespaceMessages, preexisting: preexisting, fillSpaceNewestBefore: fillSpaceNewestBefore[key], location: location)
                    } else {
                        var check: PostboxIndexCheck?
                        if let anchor = leanAnchorsBefore[key], !PostboxImpl.holdsAnIdInTwoThreads(namespaceMessages) {
                            check = self.beginIndexCheck(peerId: peerId, namespace: namespace, anchor: anchor) {
                                self.storeThroughLeanIndex(peerId: peerId, namespace: namespace, anchor: anchor, newest: newestBefore[key], messages: namespaceMessages, preexisting: preexisting, fillSpaceNewestBefore: leanFillSpaceNewestBefore[key], location: location)
                            }
                        }
                        self.storeKeepingHistoryAnchor(peerId: peerId, namespace: namespace, anchor: anchorsBefore[key] ?? MessageHistoryAnchor.none, messages: namespaceMessages, preexisting: preexisting, fillSpaceNewestBefore: fillSpaceNewestBefore[key], location: location)
                        self.endIndexCheck(check)
                    }
                    if !heldBefore.isEmpty {
                        self.retagHeldMessages(transaction: transaction, messages: namespaceMessages, heldBefore: heldBefore)
                    }
                } else {
                    switch location {
                    case .Random, .Fill:
                        break
                    case .UpperHistoryBlock, .InOrder:
                        if let earliest = namespaceMessages.compactMap({ message -> MessageId.Id? in
                            if case let .Id(id) = message.id {
                                return id.id
                            }
                            return nil
                        }).min() {
                            self.messageHistoryHoleIndexTable.remove(peerId: peerId, namespace: namespace, space: .everywhere, range: earliest ... (Int32.max - 1), operations: &self.currentPeerHoleOperations)
                        }
                    }
                }
            }
            
            if let bag = self.installedMessageActionsByPeerId[peerId] {
                for f in bag.copyItems() {
                    f(peerMessages, transaction)
                }
            }
            
            if let bag = self.installedStoreOrUpdateMessageActionsByPeerId[peerId] {
                for f in bag.copyItems() {
                    f.addOrUpdate(messages: peerMessages, transaction: transaction)
                }
            }
        }
        
        return addResult
    }
    
    /// Whether a store's copy of a message can put it in a space that keeps holes: one of the hole tags, or a custom tag.
    private func mayJoinASpace(_ message: StoreMessage) -> Bool {
        guard case let .Id(id) = message.id else {
            return false
        }
        let holeTags = self.seedConfiguration.messageHoles[id.peerId.namespace]?[id.namespace] ?? []
        if holeTags.contains(where: { message.tags.contains($0) }) {
            return true
        }
        return !self.seedConfiguration.customTagsFromAttributes(message.attributes).isEmpty
    }

    /// A store over a message the chat holds rewrites it in place (the message table's `.InsertExistingMessage`), as
    /// `updateMessage` does, and R2 skips a held id: so a fill's or a difference's copy carrying a tag the stored one
    /// lacked (a pin whose update was missed) gets the retag's holes in each space it joins (`retagHoles`), its thread
    /// kept. Under every rule set, as `updateMessage`'s. `heldBefore`: the held messages' spaces before the rows.
    private func retagHeldMessages(transaction: Transaction, messages: [StoreMessage], heldBefore: [MessageId: HeldMessageSpaces]) {
        var seen = Set<MessageId>()
        for message in messages {
            guard case let .Id(id) = message.id, let held = heldBefore[id], seen.insert(id).inserted else {
                continue
            }
            guard let index = self.messageHistoryIndexTable.getIndex(id), let stored = self.messageHistoryTable.getMessage(index), stored.threadId == held.threadId else {
                continue
            }
            self.retagHoles(transaction: transaction, id: id, threadId: stored.threadId, tags: (held.tags, stored.tags), customTags: (held.customTags, stored.customTags))
        }
    }

    fileprivate func countIncomingMessage(id: MessageId) {
        let (combinedState, _) = self.readStateTable.addIncomingMessages(id.peerId, indices: Set([MessageIndex(id: id, timestamp: 1)]))
        if self.currentOperationsByPeerId[id.peerId] == nil {
            self.currentOperationsByPeerId[id.peerId] = []
        }
        if let combinedState = combinedState {
        self.currentOperationsByPeerId[id.peerId]!.append(.UpdateReadState(id.peerId, combinedState))
        }
    }
    
    /// R2 and R3 for a chat that keeps a history anchor (the no-hidden-gap design; `AddMessagesLocation`), then the
    /// derived anchor. `fillSpaceNewestBefore`: a `.Fill`'s own space's newest stored id before the store.
    private func storeKeepingHistoryAnchor(peerId: PeerId, namespace: MessageId.Namespace, anchor: MessageHistoryAnchor, messages: [StoreMessage], preexisting: Set<MessageId>, fillSpaceNewestBefore: MessageId.Id?, location: AddMessagesLocation) {
        let a: MessageId.Id
        if case let .id(id) = anchor {
            a = id
        } else {
            a = 0
        }
        let stored: [(id: MessageId.Id, message: StoreMessage)] = messages.compactMap { message in
            if case let .Id(id) = message.id {
                return (id.id, message)
            }
            return nil
        }
        guard let highest = stored.map({ $0.id }).max(), let lowest = stored.map({ $0.id }).min() else {
            return
        }
        let new = stored.filter { !preexisting.contains(MessageId(peerId: peerId, namespace: namespace, id: $0.id)) }
        switch location {
        case .Random, .UpperHistoryBlock:
            for (id, message) in new where id > a + 1 {
                self.addHoleBelow(peerId: peerId, namespace: namespace, message: message, range: (a + 1) ... (id - 1), skipping: nil)
            }
            if case .UpperHistoryBlock = location, highest > a {
                self.clearHolesAbove(peerId: peerId, namespace: namespace, from: highest)
            }
        case .InOrder:
            if case .id = anchor {
                if highest >= a + 1 {
                    self.messageHistoryHoleIndexTable.remove(peerId: peerId, namespace: namespace, space: .everywhere, range: (a + 1) ... highest, operations: &self.currentPeerHoleOperations)
                    // Every space is complete there, so the threads it delivers to lose their holes there too (a comment
                    // thread's view reads them: a stale one above what it loaded would hold a comment back).
                    for threadId in Set(stored.compactMap { $0.message.threadId }).sorted() where self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false {
                        self.messageHistoryThreadHoleIndexTable.remove(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: (a + 1) ... highest, operations: &self.currentPeerHoleOperations)
                    }
                    // And the custom tags' spaces it delivers to (P4), never read or not.
                    var clearedCustomSpaces: [(tag: MemoryBuffer, threadId: Int64?)] = []
                    for (_, message) in stored {
                        for space in self.customTagSpaces(peerId: peerId, namespace: namespace, message: message) where !clearedCustomSpaces.contains(where: { $0.tag == space.tag && $0.threadId == space.threadId }) {
                            clearedCustomSpaces.append(space)
                            self.removeCustomTagHoles(peerId: peerId, threadId: space.threadId, namespace: namespace, tag: space.tag, range: (a + 1) ... highest)
                        }
                    }
                }
            } else if lowest > 1 {
                self.addHoleInEverySpace(peerId: peerId, namespace: namespace, range: 1 ... (lowest - 1))
            }
            if highest > a {
                self.clearHolesAbove(peerId: peerId, namespace: namespace, from: highest)
            }
            self.messageHistoryAnchorTable.set(peerId: peerId, namespace: namespace, anchor: .id(max(a, highest)))
        case let .Fill(space, threadId, range):
            let mainFill: Bool
            if case .everywhere = space, threadId == nil {
                mainFill = true
            } else {
                mainFill = false
            }
            for (id, message) in new where id > a + 1 {
                let upper = mainFill ? range.lowerBound - 1 : id - 1
                if upper >= a + 1 {
                    self.addHoleBelow(peerId: peerId, namespace: namespace, message: message, range: (a + 1) ... upper, skipping: (space, threadId))
                }
            }
            // A page that reaches the range proves its own space from the range's start; one below it (a confirming
            // chat's plan, cut just above a candidate) from its own lowest message.
            let provenFrom = highest >= range.lowerBound ? range.lowerBound : lowest
            self.holeFillSpaceBelowPage(peerId: peerId, namespace: namespace, space: space, threadId: threadId, provenFrom: provenFrom, anchor: a, newestBefore: fillSpaceNewestBefore)
        }
        self.raiseMessageHistoryAnchor(peerId: peerId, namespace: namespace)
    }

    /// The newest id stored in a history space by id, where it is above `floor`; where it is not, an id at most `floor`, so
    /// the higher of the two is exact (every caller takes it). Nil when the space stores nothing. The main history's is
    /// its top in the id index; every other space (a thread's, a tag's, a thread's tag's, a custom tag's) is keyed by date
    /// (`MessageIndex`), whose newest is the newest by id but for imported history, an old date above newer ids
    /// (`newestStoredIdAbove`). A fill's floor below its page and TelegramCore's I-2 read it (Task 8 of the C4a.2 plan: by
    /// date, the floor held more holes and I-2 kept fewer, taking a hole off an unstored message below an imported one).
    fileprivate func newestStoredId(peerId: PeerId, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, threadId: Int64?, floor: MessageId.Id) -> MessageId.Id? {
        switch space {
        case .everywhere:
            guard let threadId else {
                return self.messageHistoryTable.topIndexEntry(peerId: peerId, namespace: namespace)?.id.id
            }
            let table = self.messageHistoryThreadsTable
            return self.newestStoredIdAbove(peerId: peerId, namespace: namespace, floor: floor, newestByDate: table.getTop(peerId: peerId, threadId: threadId, namespaces: [namespace]), contains: { table.entryExists(threadId: threadId, index: $0) }, earlier: { table.earlierIndices(threadId: threadId, peerId: peerId, namespace: namespace, index: $0, includeFrom: false, count: $1) })
        case let .tag(tag):
            if let threadId {
                let table = self.messageHistoryThreadTagsTable
                return self.newestStoredIdAbove(peerId: peerId, namespace: namespace, floor: floor, newestByDate: table.latestIndex(tag: tag, threadId: threadId, peerId: peerId, namespace: namespace), contains: { table.entryExists(tag: tag, threadId: threadId, index: $0) }, earlier: { table.earlierIndices(tag: tag, threadId: threadId, peerId: peerId, namespace: namespace, index: $0, includeFrom: false, count: $1) })
            }
            let table = self.messageHistoryTagsTable
            return self.newestStoredIdAbove(peerId: peerId, namespace: namespace, floor: floor, newestByDate: table.latestIndex(tag: tag, peerId: peerId, namespace: namespace), contains: { table.entryExists(tag: tag, index: $0) }, earlier: { table.earlierIndices(tag: tag, peerId: peerId, namespace: namespace, index: $0, includeFrom: false, count: $1) })
        case let .customTag(customTag, regularTag):
            if let regularTag {
                let table = self.messageCustomTagWithTagTable
                return self.newestStoredIdAbove(peerId: peerId, namespace: namespace, floor: floor, newestByDate: table.latestIndex(threadId: threadId, tag: customTag, regularTag: regularTag.rawValue, peerId: peerId, namespace: namespace), contains: { table.entryExists(threadId: threadId, tag: customTag, regularTag: regularTag.rawValue, index: $0) }, earlier: { table.earlierIndices(threadId: threadId, tag: customTag, regularTag: regularTag.rawValue, peerId: peerId, namespace: namespace, index: $0, includeFrom: false, count: $1) })
            }
            let table = self.messageCustomTagTable
            return self.newestStoredIdAbove(peerId: peerId, namespace: namespace, floor: floor, newestByDate: table.latestIndex(threadId: threadId, tag: customTag, peerId: peerId, namespace: namespace), contains: { table.entryExists(threadId: threadId, tag: customTag, index: $0) }, earlier: { table.earlierIndices(threadId: threadId, tag: customTag, peerId: peerId, namespace: namespace, index: $0, includeFrom: false, count: $1) })
        }
    }

    /// A date-keyed space's newest stored id by id where it is above `floor`, from its newest by date (`newestByDate`, nil
    /// when the space stores nothing; `contains` and `earlier` read the space: a message's membership, and the indices
    /// below one by date, newest first). `MessageIndex` orders by date first, so a member with a higher id than the newest
    /// by date is dated strictly before it. Two walks, in turns of growing chunks, end the read, whichever ends first: the
    /// id index from the top down to the higher of `floor` and the newest by date, looking up in the space only the
    /// messages dated before it (the first member found is the newest), and the space below its newest by date (its highest
    /// id is). So it costs about twice the shorter walk: nothing for a chat anchored near its top, a few reads for a rare
    /// tag.
    private func newestStoredIdAbove(peerId: PeerId, namespace: MessageId.Namespace, floor: MessageId.Id, newestByDate: MessageIndex?, contains: (MessageIndex) -> Bool, earlier: (MessageIndex, Int) -> [MessageIndex]) -> MessageId.Id? {
        guard let newest = newestByDate else {
            return nil
        }
        let bound = max(newest.id.id, floor, 0)
        guard bound < Int32.max else {
            return newest.id.id
        }
        var idTop = Int32.max
        var below = newest
        var highest = newest.id.id
        var chunk = 16
        while true {
            let above = self.messageHistoryIndexTable.indicesDescending(peerId: peerId, namespace: namespace, range: (bound + 1) ... idTop, limit: chunk)
            for index in above where index.timestamp < newest.timestamp && contains(index) {
                return index.id.id
            }
            guard above.count == chunk, let lowestAbove = above.last, lowestAbove.id.id > bound + 1 else {
                return newest.id.id
            }
            idTop = lowestAbove.id.id - 1
            let older = earlier(below, chunk)
            for index in older where index.id.id > highest {
                highest = index.id.id
            }
            guard older.count == chunk, let oldest = older.last else {
                return highest
            }
            below = oldest
            chunk = min(chunk * 2, 1024)
        }
    }

    /// `.Fill`'s own space is proven only from `provenFrom` up (the range the fill closes, from its start, or from the
    /// page's lowest message when the page lies below that range) and where it was before: at or below the space's
    /// floor, the highest of the anchor, the space's newest message stored before the page (below it the space was stored
    /// or holed already) and, for a thread, its fill mark. Between the floor and `provenFrom` nothing is known (a comment
    /// link's page above a thread closed to its top earlier, comments made unseen since; below a private chat's page, a
    /// message the account's difference still owes): what of it is not under a hole of the space already is holed there.
    /// A fill over its hole adds nothing (the hole reaches down to the floor).
    private func holeFillSpaceBelowPage(peerId: PeerId, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, threadId: Int64?, provenFrom: MessageId.Id, anchor: MessageId.Id, newestBefore: MessageId.Id?) {
        var floor = max(anchor, newestBefore ?? 0)
        if let threadId, case .everywhere = space, let mark = self.messageHistoryMetadataTable.threadFillMark(peerId: peerId, threadId: threadId, namespace: namespace), mark < Int32.max {
            floor = max(floor, mark)
        }
        guard floor < provenFrom - 1 else {
            return
        }
        let below: ClosedRange<MessageId.Id> = (floor + 1) ... (provenFrom - 1)
        var missing = IndexSet(integersIn: Int(below.lowerBound) ... Int(below.upperBound))
        switch space {
        case .everywhere:
            if let threadId {
                guard self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false else {
                    return
                }
                missing.subtract(self.messageHistoryThreadHoleIndexTable.closest(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: below))
                for part in missing.rangeView {
                    self.messageHistoryThreadHoleIndexTable.add(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: Int32(part.lowerBound) ... Int32(part.upperBound - 1), includeTags: false, operations: &self.currentPeerHoleOperations)
                }
            } else {
                missing.subtract(self.messageHistoryHoleIndexTable.closest(peerId: peerId, namespace: namespace, space: .everywhere, range: below))
                for part in missing.rangeView {
                    self.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: namespace, space: .everywhere, range: Int32(part.lowerBound) ... Int32(part.upperBound - 1), includeTags: false, operations: &self.currentPeerHoleOperations)
                }
            }
        case let .tag(tag):
            guard self.seedConfiguration.messageHoles[peerId.namespace]?[namespace]?.contains(tag) ?? false else {
                return
            }
            if let threadId {
                // A thread's tag space (a topic's media tab) is holed below its page as any other space is (D18).
                guard self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false else {
                    return
                }
                missing.subtract(self.messageHistoryThreadHoleIndexTable.closest(peerId: peerId, threadId: threadId, namespace: namespace, space: .tag(tag), range: below))
                for part in missing.rangeView {
                    self.messageHistoryThreadHoleIndexTable.add(peerId: peerId, threadId: threadId, namespace: namespace, space: .tag(tag), range: Int32(part.lowerBound) ... Int32(part.upperBound - 1), operations: &self.currentPeerHoleOperations)
                }
            } else {
                missing.subtract(self.messageHistoryHoleIndexTable.closest(peerId: peerId, namespace: namespace, space: .tag(tag), range: below))
                for part in missing.rangeView {
                    self.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: namespace, space: .tag(tag), range: Int32(part.lowerBound) ... Int32(part.upperBound - 1), operations: &self.currentPeerHoleOperations)
                }
            }
        case let .customTag(customTag, regularTag):
            // A custom tag's space (Saved Messages' tag filter; P4 of the C4a.2 plan), with or without a regular tag, is
            // holed below its page as a thread's spaces are (D18). Its view read it first, so it is initialized.
            guard self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false else {
                return
            }
            if let regularTag {
                guard self.seedConfiguration.messageHoles[peerId.namespace]?[namespace]?.contains(regularTag) ?? false else {
                    return
                }
                missing.subtract(self.messageCustomTagWithTagHoleIndexTable.closest(peerId: peerId, threadId: threadId, tag: customTag, regularTag: regularTag.rawValue, namespace: namespace, range: below))
                for part in missing.rangeView {
                    self.messageCustomTagWithTagHoleIndexTable.add(peerId: peerId, threadId: threadId, tag: customTag, regularTag: regularTag.rawValue, namespace: namespace, range: Int32(part.lowerBound) ... Int32(part.upperBound - 1), operations: &self.currentPeerHoleOperations)
                }
            } else {
                missing.subtract(self.messageCustomTagHoleIndexTable.closest(peerId: peerId, threadId: threadId, tag: customTag, namespace: namespace, range: below))
                for part in missing.rangeView {
                    self.messageCustomTagHoleIndexTable.add(peerId: peerId, threadId: threadId, tag: customTag, namespace: namespace, range: Int32(part.lowerBound) ... Int32(part.upperBound - 1), operations: &self.currentPeerHoleOperations)
                }
            }
        }
    }

    /// Where a custom tag of a message of thread `threadId` keeps holes (P4 of the C4a.2 plan: Saved Messages' reaction
    /// tags, the Lean history model's pseudo-threads `customThread`): the whole chat, and the message's thread where the
    /// seed gives it holes (`messageThreadHoles`, as a thread's; the index's view crosses the thread as 0 otherwise); none
    /// when the seed gives the whole chat's custom spaces none (the view crosses no custom tag then).
    private func customTagThreads(peerId: PeerId, namespace: MessageId.Namespace, threadId: Int64?) -> [Int64?] {
        guard self.seedConfiguration.messageThreadHoles(peerId.namespace, nil)?.contains(namespace) ?? false else {
            return []
        }
        var result: [Int64?] = [nil]
        if let threadId, self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false {
            result.append(threadId)
        }
        return result
    }

    /// The custom tag spaces a message lies in, without a regular tag: each of its custom tags (as the message table
    /// indexes them) where `customTagThreads` says.
    private func customTagSpaces(peerId: PeerId, namespace: MessageId.Namespace, message: StoreMessage) -> [(tag: MemoryBuffer, threadId: Int64?)] {
        return self.customTagSpaces(peerId: peerId, namespace: namespace, attributes: message.attributes, threadId: message.threadId)
    }

    private func customTagSpaces(peerId: PeerId, namespace: MessageId.Namespace, attributes: [MessageAttribute], threadId messageThreadId: Int64?) -> [(tag: MemoryBuffer, threadId: Int64?)] {
        let customTags = self.seedConfiguration.customTagsFromAttributes(attributes)
        if customTags.isEmpty {
            return []
        }
        let threadIds = self.customTagThreads(peerId: peerId, namespace: namespace, threadId: messageThreadId)
        var result: [(tag: MemoryBuffer, threadId: Int64?)] = []
        for customTag in customTags {
            for threadId in threadIds {
                result.append((customTag, threadId))
            }
        }
        return result
    }

    /// `[lo, hi]` added in custom tag `tag`'s own space (`MessageCustomTagHoleIndexTable`, which seeds itself on any touch:
    /// the model's pseudo-thread's own space, always reached) when `own`, and in its space of each of `regularTags` only
    /// where that is initialized (`MessageCustomTagWithTagHoleIndexTable`: lazy, as a thread's tag space).
    private func addCustomTagHoles(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, tag: MemoryBuffer, own: Bool, regularTags: [MessageTags], range: ClosedRange<MessageId.Id>) {
        if own {
            self.messageCustomTagHoleIndexTable.add(peerId: peerId, threadId: threadId, tag: tag, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
        }
        for regularTag in regularTags {
            self.messageCustomTagWithTagHoleIndexTable.addIfInitialized(peerId: peerId, threadId: threadId, tag: tag, regularTag: regularTag.rawValue, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
        }
    }

    /// `[lo, hi]` taken out of custom tag `tag`'s own space and its initialized space of every hole tag (in-order
    /// delivery's clear, as a thread's `.everywhere` remove).
    private func removeCustomTagHoles(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, tag: MemoryBuffer, range: ClosedRange<MessageId.Id>) {
        self.messageCustomTagHoleIndexTable.remove(peerId: peerId, threadId: threadId, tag: tag, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
        for regularTag in self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? [] {
            self.messageCustomTagWithTagHoleIndexTable.removeIfInitialized(peerId: peerId, threadId: threadId, tag: tag, regularTag: regularTag.rawValue, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
        }
    }

    /// R2's hole below `message`, in each space it lies in (the main history without the tag fan-out, its tags, its
    /// thread, its custom tags'), but `skipping` (a fill's own space and thread).
    private func addHoleBelow(peerId: PeerId, namespace: MessageId.Namespace, message: StoreMessage, range: ClosedRange<MessageId.Id>, skipping: (space: MessageHistoryHoleOperationSpace, threadId: Int64?)?) {
        self.addHoleBelow(peerId: peerId, namespace: namespace, tags: message.tags, threadId: message.threadId, attributes: message.attributes, range: range, skipping: skipping)
    }

    /// `addHoleBelow` for a message of tags `tags`, thread `threadId` and attributes `attributes` (a stored message's, as a
    /// clear deletes it).
    private func addHoleBelow(peerId: PeerId, namespace: MessageId.Namespace, tags messageTags: MessageTags, threadId messageThreadId: Int64?, attributes: [MessageAttribute], range: ClosedRange<MessageId.Id>, skipping: (space: MessageHistoryHoleOperationSpace, threadId: Int64?)?) {
        let skipsMain: Bool
        if let skipping, case .everywhere = skipping.space, skipping.threadId == nil {
            skipsMain = true
        } else {
            skipsMain = false
        }
        if !skipsMain {
            self.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: namespace, space: .everywhere, range: range, includeTags: false, operations: &self.currentPeerHoleOperations)
        }
        for tag in self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? [] where messageTags.contains(tag) {
            if let skipping, case let .tag(skippedTag) = skipping.space, skippedTag == tag, skipping.threadId == nil {
                continue
            }
            self.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: namespace, space: .tag(tag), range: range, operations: &self.currentPeerHoleOperations)
        }
        if let threadId = messageThreadId, self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false {
            var skipsThread = false
            if let skipping, case .everywhere = skipping.space, skipping.threadId == threadId {
                skipsThread = true
            }
            if !skipsThread {
                self.messageHistoryThreadHoleIndexTable.add(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: range, includeTags: false, operations: &self.currentPeerHoleOperations)
            }
            // The thread's seeded spaces of the message's own tags (a topic's media tab), as the main history's tags above;
            // an unseeded one is one hole over every id already.
            for tag in self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? [] where messageTags.contains(tag) {
                if let skipping, case let .tag(skippedTag) = skipping.space, skippedTag == tag, skipping.threadId == threadId {
                    continue
                }
                self.messageHistoryThreadHoleIndexTable.addIfSeeded(peerId: peerId, threadId: threadId, namespace: namespace, tag: tag, range: range, operations: &self.currentPeerHoleOperations)
            }
        }
        // Its custom tags' spaces (P4), in the whole chat and in its thread: each one's own space and its initialized
        // spaces of the message's own tags, as the thread's above.
        let holeTags = (self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? []).filter { messageTags.contains($0) }
        for (customTag, threadId) in self.customTagSpaces(peerId: peerId, namespace: namespace, attributes: attributes, threadId: messageThreadId) {
            func skips(_ regularTag: MessageTags?) -> Bool {
                if let skipping, case let .customTag(skippedTag, skippedRegularTag) = skipping.space, skippedTag == customTag, skippedRegularTag == regularTag, skipping.threadId == threadId {
                    return true
                }
                return false
            }
            self.addCustomTagHoles(peerId: peerId, threadId: threadId, namespace: namespace, tag: customTag, own: !skips(nil), regularTags: holeTags.filter { !skips($0) }, range: range)
        }
    }

    /// A retag's holes (P5 of the C4a.2 plan; the Lean history model's `retag`): a stored message of an anchored chat
    /// whose tags or custom tags change in place, its id and thread kept (a pin, an edit, a reaction tag on a saved
    /// message), holes below itself, from just above the anchor, in each space it joins, as `addHoleBelow` would have had
    /// it been stored with them: each tag space it joins and its thread's seeded space of each such tag; a custom tag's
    /// own space it joins and the custom tag's initialized spaces of each of its tags, a custom tag it kept in those of
    /// each tag it joins (P4); a space it leaves gets nothing. Without it a message pinned above the anchor stood in the
    /// pinned space above pinned messages the store does not hold, under no hole there. The anchor is read and raised as
    /// a store reads it. Swift's rule under either `PostboxIndexRules` until the index decides a retag.
    private func retagHoles(transaction: Transaction, id: MessageId, threadId: Int64?, tags: (previous: MessageTags, updated: MessageTags), customTags: (previous: [MemoryBuffer], updated: [MemoryBuffer])) {
        let (peerId, namespace) = (id.peerId, id.namespace)
        let holeTags = self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? []
        let joined = holeTags.filter { tags.updated.contains($0) && !tags.previous.contains($0) }
        let updatedHoleTags = holeTags.filter { tags.updated.contains($0) }
        var customJoins: [(tag: MemoryBuffer, own: Bool, regularTags: [MessageTags])] = []
        for customTag in customTags.updated {
            if !customTags.previous.contains(customTag) {
                customJoins.append((customTag, true, Array(updatedHoleTags)))
            } else if !joined.isEmpty {
                customJoins.append((customTag, false, Array(joined)))
            }
        }
        guard !joined.isEmpty || !customJoins.isEmpty, self.keepsMessageHistoryAnchor(peerId: peerId, namespace: namespace) else {
            return
        }
        let _ = self.messageHistoryAnchor(transaction: transaction, peerId: peerId, namespace: namespace)
        self.raiseMessageHistoryAnchor(peerId: peerId, namespace: namespace)
        func leanRetag() {
            // The spaces the Swift rule below holes, in its order, for the Lean index's retag.
            var spaces: [SyncIndexSpace] = joined.map { self.leanSpace(space: .tag($0), threadId: nil) }
            if let threadId, self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false {
                spaces += joined.map { self.leanSpace(space: .tag($0), threadId: threadId) }
            }
            let customThreadIds = self.customTagThreads(peerId: peerId, namespace: namespace, threadId: threadId)
            for join in customJoins {
                for customThreadId in customThreadIds {
                    if join.own {
                        spaces.append(self.leanSpace(space: .customTag(join.tag, nil), threadId: customThreadId))
                    }
                    for regularTag in join.regularTags {
                        spaces.append(self.leanSpace(space: .customTag(join.tag, regularTag), threadId: customThreadId))
                    }
                }
            }
            self.retagThroughLeanIndex(peerId: peerId, namespace: namespace, id: id.id, threadId: threadId, tags: tags.updated, customTags: customTags.updated, joined: spaces)
        }
        if self.decidesByLeanIndex {
            leanRetag()
            return
        }
        let check = self.beginIndexCheck(peerId: peerId, namespace: namespace, lean: leanRetag)
        defer {
            self.endIndexCheck(check)
        }
        var lower: MessageId.Id = 1
        if case let .id(anchor)? = self.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace) {
            lower = anchor + 1
        }
        guard lower <= id.id - 1 else {
            return
        }
        let range = lower ... (id.id - 1)
        for tag in joined {
            self.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: namespace, space: .tag(tag), range: range, operations: &self.currentPeerHoleOperations)
        }
        if let threadId, self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false {
            for tag in joined {
                self.messageHistoryThreadHoleIndexTable.addIfSeeded(peerId: peerId, threadId: threadId, namespace: namespace, tag: tag, range: range, operations: &self.currentPeerHoleOperations)
            }
        }
        let customThreadIds = self.customTagThreads(peerId: peerId, namespace: namespace, threadId: threadId)
        for join in customJoins {
            for customThreadId in customThreadIds {
                self.addCustomTagHoles(peerId: peerId, threadId: customThreadId, namespace: namespace, tag: join.tag, own: join.own, regularTags: join.regularTags, range: range)
            }
        }
    }

    /// Holes of the main history and its tags from `id` up go when nothing of the chat is stored above `id` (a missing
    /// tail is no hidden gap). Callers clear only for a batch above the anchor: one at or below it (an owed message a fill
    /// to the top passed, the page above it deleted since) proves nothing of what lies above it, so the next owed message
    /// and a message stored just above the anchor under a hole for its next fill keep their holes.
    private func clearHolesAbove(peerId: PeerId, namespace: MessageId.Namespace, from id: MessageId.Id) {
        if let top = self.getTopPeerMessageIndex(peerId: peerId, namespace: namespace), top.id.id > id {
            return
        }
        self.messageHistoryHoleIndexTable.remove(peerId: peerId, namespace: namespace, space: .everywhere, range: id ... (Int32.max - 1), operations: &self.currentPeerHoleOperations)
    }

    /// The derived anchor (the no-hidden-gap design, the spike's finding): the anchor rises to just below the lowest hole
    /// of the main history above it, at most the newest stored message. The main history holds every message, so where it
    /// has no hole every space is complete.
    private func raiseMessageHistoryAnchor(peerId: PeerId, namespace: MessageId.Namespace) {
        if self.leanIndexDecides(peerId: peerId, namespace: namespace) {
            self.raiseThroughLeanIndex(peerId: peerId, namespace: namespace)
            return
        }
        let check = self.beginIndexCheck(peerId: peerId, namespace: namespace) {
            self.raiseThroughLeanIndex(peerId: peerId, namespace: namespace)
        }
        self.raiseMessageHistoryAnchorBySwift(peerId: peerId, namespace: namespace)
        self.endIndexCheck(check)
    }

    /// `raiseMessageHistoryAnchor`'s Swift rule (a store's raise before its rows under `.checked`: part of the store's
    /// check).
    private func raiseMessageHistoryAnchorBySwift(peerId: PeerId, namespace: MessageId.Namespace) {
        guard case let .id(a)? = self.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace) else {
            return
        }
        guard let newest = self.getTopPeerMessageIndex(peerId: peerId, namespace: namespace)?.id.id, newest > a else {
            return
        }
        var raised = newest
        if let lowestHole = self.messageHistoryHoleIndexTable.lowestHoleBound(peerId: peerId, namespace: namespace, space: .everywhere, above: a) {
            raised = min(raised, lowestHole - 1)
        }
        if raised > a {
            self.messageHistoryAnchorTable.set(peerId: peerId, namespace: namespace, anchor: .id(raised))
        }
    }

    fileprivate func addHoleInEverySpace(peerId: PeerId, namespace: MessageId.Namespace, range: ClosedRange<MessageId.Id>) {
        if self.leanIndexDecides(peerId: peerId, namespace: namespace) {
            self.addHoleEverywhereThroughLeanIndex(peerId: peerId, namespace: namespace, range: range)
            return
        }
        let check = self.beginIndexCheck(peerId: peerId, namespace: namespace) {
            self.addHoleEverywhereThroughLeanIndex(peerId: peerId, namespace: namespace, range: range)
        }
        defer {
            self.endIndexCheck(check)
        }
        self.writeHole(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: range)
        // Every thread with stored history, and every thread whose hole index is initialized with nothing stored (an empty
        // thread filled to its end); a thread with neither starts as one hole when first read.
        let threadIds = self.messageHistoryThreadsTable.threadIds(peerId: peerId, namespace: namespace).union(self.messageHistoryMetadataTable.threadIdsWithInitializedHoleIndex(peerId: peerId))
        // A thread's hole starts above its fill mark: every message of it made after that fill has a higher id, and every
        // one at or below it is stored or under a hole of the thread (a too-long answer just after a comments open asks
        // the opened thread nothing again).
        for threadId in threadIds.sorted() where self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false {
            var lower = range.lowerBound
            if let mark = self.messageHistoryMetadataTable.threadFillMark(peerId: peerId, threadId: threadId, namespace: namespace), mark < Int32.max {
                lower = max(lower, mark + 1)
            }
            if lower <= range.upperBound {
                self.messageHistoryThreadHoleIndexTable.add(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: lower ... range.upperBound, includeTags: false, operations: &self.currentPeerHoleOperations)
            }
            // The thread's seeded tag spaces (a topic's media tab) over the whole range: the mark proves the thread's own
            // space only, and an own-space hole below it need not be one of each tag space (R2 holes only the stored
            // message's tags). An unseeded one is one hole over every id already.
            for tag in self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? [] {
                self.messageHistoryThreadHoleIndexTable.addIfSeeded(peerId: peerId, threadId: threadId, namespace: namespace, tag: tag, range: range, operations: &self.currentPeerHoleOperations)
            }
        }
        // Every custom tag space written down (P4: the model's pseudo-threads among `writtenThreads`), over the whole
        // range (a custom tag has no fill mark): an initialized own space, an initialized space with a tag. One never
        // written is one hole over every id already.
        let holeTags = self.seedConfiguration.messageHoles[peerId.namespace]?[namespace] ?? []
        for space in self.messageHistoryMetadataTable.initializedCustomTagSpaces(peerId: peerId) where self.seedConfiguration.messageThreadHoles(peerId.namespace, space.threadId)?.contains(namespace) ?? false {
            guard let tag = self.messageCustomTagIdTable.tag(id: space.tag) else {
                continue
            }
            self.messageCustomTagHoleIndexTable.add(peerId: peerId, threadId: space.threadId, tag: tag, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
        }
        for space in self.messageHistoryMetadataTable.initializedCustomTagWithTagSpaces(peerId: peerId) where holeTags.contains(MessageTags(rawValue: space.regularTag)) && (self.seedConfiguration.messageThreadHoles(peerId.namespace, space.threadId)?.contains(namespace) ?? false) {
            guard let tag = self.messageCustomTagIdTable.tag(id: space.tag) else {
                continue
            }
            self.messageCustomTagWithTagHoleIndexTable.addIfInitialized(peerId: peerId, threadId: space.threadId, tag: tag, regularTag: space.regularTag, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
        }
    }

    fileprivate func raiseMessageHistoryThreadFillMark(peerId: PeerId, threadId: Int64, namespace: MessageId.Namespace, closed: IndexSet, to id: MessageId.Id) -> Bool {
        if self.leanIndexDecides(peerId: peerId, namespace: namespace) {
            return self.raiseMarkThroughLeanIndex(peerId: peerId, threadId: threadId, namespace: namespace, closed: closed, to: id)
        }
        let check = self.beginIndexCheck(peerId: peerId, namespace: namespace) {
            let _ = self.raiseMarkThroughLeanIndex(peerId: peerId, threadId: threadId, namespace: namespace, closed: closed, to: id)
        }
        defer {
            self.endIndexCheck(check)
        }
        let mark = self.messageHistoryMetadataTable.threadFillMark(peerId: peerId, threadId: threadId, namespace: namespace)
        var floor = mark ?? 0
        if case let .id(anchor)? = self.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace) {
            floor = max(floor, anchor)
        }
        if id <= floor {
            return true
        }
        var unproven = IndexSet(integersIn: Int(floor) + 1 ... Int(id))
        unproven.subtract(closed)
        if !unproven.isEmpty {
            let holes = self.messageHistoryThreadHoleIndexTable.closest(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            unproven.subtract(holes)
        }
        guard unproven.isEmpty else {
            return false
        }
        self.messageHistoryMetadataTable.setThreadFillMark(peerId: peerId, threadId: threadId, namespace: namespace, id: id)
        return true
    }

    func addHole(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, range: ClosedRange<MessageId.Id>) {
        if self.leanIndexDecides(peerId: peerId, namespace: namespace) {
            self.addHoleThroughLeanIndex(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: range)
            return
        }
        let check = self.beginIndexCheck(peerId: peerId, namespace: namespace) {
            self.addHoleThroughLeanIndex(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: range)
        }
        self.writeHole(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: range)
        self.endIndexCheck(check)
    }

    /// `addHole`'s writes: the addition recorded, the hole written in `space` (the main history's and a thread's own space
    /// through their tags). The Swift rule's, and the Lean index's `addEverywhere`.
    func writeHole(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, range: ClosedRange<MessageId.Id>) {
        self.holeAdditions.record(peerId: peerId, namespace: namespace, range: range)
        switch space {
        case let .customTag(customTag, regularTag):
            if let regularTag {
                self.messageCustomTagWithTagHoleIndexTable.add(peerId: peerId, threadId: threadId, tag: customTag, regularTag: regularTag.rawValue, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
            } else {
                self.messageCustomTagHoleIndexTable.add(peerId: peerId, threadId: threadId, tag: customTag, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
            }
        case .everywhere, .tag:
            let mappedSpace: MessageHistoryHoleSpace
            if case let .tag(tag) = space {
                mappedSpace = .tag(tag)
            } else {
                mappedSpace = .everywhere
            }
            if let threadId = threadId {
                self.messageHistoryThreadHoleIndexTable.add(peerId: peerId, threadId: threadId, namespace: namespace, space: mappedSpace, range: range, operations: &self.currentPeerHoleOperations)
            } else {
                self.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: namespace, space: mappedSpace, range: range, operations: &self.currentPeerHoleOperations)
            }
        }
    }
    
    /// The invalidated summaries of `tag` in `namespaces` (the one-time counter conversion: their tag is gone).
    func removeInvalidatedMessageTagSummaries(tag: MessageTags, namespaces: Set<MessageId.Namespace>) {
        for namespace in namespaces {
            for entry in self.invalidatedMessageHistoryTagsSummaryTable.get(tagMask: tag, namespace: namespace) {
                self.invalidatedMessageHistoryTagsSummaryTable.remove(entry, operations: &self.currentInvalidateMessageTagSummaries)
            }
        }
    }

    /// `Transaction.closeHistoryRange`'s removal, and the retired tags' (`MessageCounterConversion`: a space no view reads
    /// again, so it claims nothing). Not public: every claim outside Postbox is a named move.
    func removeHole(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, range: ClosedRange<MessageId.Id>) {
        if self.leanIndexDecides(peerId: peerId, namespace: namespace) {
            self.closeRangeThroughLeanIndex(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: range)
            if threadId == nil, case .everywhere = space {
                self.raiseMessageHistoryAnchor(peerId: peerId, namespace: namespace)
            }
            return
        }
        // Under `.checked` the removal is the range's close, the raise after it a rule of its own.
        let check = self.beginIndexCheck(peerId: peerId, namespace: namespace) {
            self.closeRangeThroughLeanIndex(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: range)
        }
        var raises = false
        switch space {
        case let .customTag(customTag, regularTag):
            if let regularTag {
                self.messageCustomTagWithTagHoleIndexTable.remove(peerId: peerId, threadId: threadId, tag: customTag, regularTag: regularTag.rawValue, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
            } else {
                self.messageCustomTagHoleIndexTable.remove(peerId: peerId, threadId: threadId, tag: customTag, namespace: namespace, range: range, operations: &self.currentPeerHoleOperations)
            }
        case .everywhere, .tag:
            let mappedSpace: MessageHistoryHoleSpace
            if case let .tag(tag) = space {
                mappedSpace = .tag(tag)
            } else {
                mappedSpace = .everywhere
            }
            if let threadId = threadId {
                self.messageHistoryThreadHoleIndexTable.remove(peerId: peerId, threadId: threadId, namespace: namespace, space: mappedSpace, range: range, operations: &self.currentPeerHoleOperations)
            } else {
                self.messageHistoryHoleIndexTable.remove(peerId: peerId, namespace: namespace, space: mappedSpace, range: range, operations: &self.currentPeerHoleOperations)
                if case .everywhere = mappedSpace, self.keepsMessageHistoryAnchor(peerId: peerId, namespace: namespace) {
                    raises = true
                }
            }
        }
        self.endIndexCheck(check)
        if raises {
            self.raiseMessageHistoryAnchor(peerId: peerId, namespace: namespace)
        }
    }
    
    fileprivate func storeSentMessageInPlace(transaction: Transaction, id: MessageId, sequenced: Bool) {
        guard self.keepsMessageHistoryAnchor(peerId: id.peerId, namespace: id.namespace) else {
            return
        }
        if self.decidesByLeanIndex {
            self.sentInPlaceThroughLeanIndex(transaction: transaction, id: id, sequenced: sequenced)
            self.raiseMessageHistoryAnchor(peerId: id.peerId, namespace: id.namespace)
            return
        }
        let check = self.beginIndexCheck(peerId: id.peerId, namespace: id.namespace) {
            self.sentInPlaceThroughLeanIndex(transaction: transaction, id: id, sequenced: sequenced)
        }
        // Without a pts the message lies out of order: R2 below it in every space it lies in, as `.Random` holes.
        if !sequenced, let message = self.getMessage(id) {
            var anchor: MessageId.Id = 0
            if case let .id(value)? = self.messageHistoryAnchor(transaction: transaction, peerId: id.peerId, namespace: id.namespace) {
                anchor = value
            }
            if id.id > anchor + 1 {
                self.addHoleBelow(peerId: id.peerId, namespace: id.namespace, tags: message.tags, threadId: message.threadId, attributes: message.attributes, range: (anchor + 1) ... (id.id - 1), skipping: nil)
            }
        }
        self.endIndexCheck(check)
        self.raiseMessageHistoryAnchor(peerId: id.peerId, namespace: id.namespace)
    }

    fileprivate func markHistoryStart(peerId: PeerId, namespace: MessageId.Namespace, threadId: Int64?, id: MessageId.Id) {
        guard id >= 2 else {
            return
        }
        if self.leanIndexDecides(peerId: peerId, namespace: namespace) {
            self.historyStartThroughLeanIndex(peerId: peerId, namespace: namespace, threadId: threadId, id: id)
            if threadId == nil {
                self.raiseMessageHistoryAnchor(peerId: peerId, namespace: namespace)
            }
            return
        }
        let range: ClosedRange<MessageId.Id> = 1 ... min(id - 1, Int32.max - 1)
        let check = self.beginIndexCheck(peerId: peerId, namespace: namespace) {
            self.historyStartThroughLeanIndex(peerId: peerId, namespace: namespace, threadId: threadId, id: id)
        }
        if let threadId {
            self.messageHistoryThreadHoleIndexTable.remove(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: range, operations: &self.currentPeerHoleOperations)
        } else {
            self.removeHoleInEverySpace(peerId: peerId, namespace: namespace, range: range)
        }
        self.endIndexCheck(check)
        if threadId == nil, self.keepsMessageHistoryAnchor(peerId: peerId, namespace: namespace) {
            self.raiseMessageHistoryAnchor(peerId: peerId, namespace: namespace)
        }
    }

    fileprivate func recalculateChatListGroupStats(groupId: PeerGroupId) {
        let summary = self.chatListIndexTable.reindexPeerGroupUnreadCounts(postbox: self, groupId: groupId)
        self.groupMessageStatsTable.set(groupId: groupId, summary: summary)
        self.currentUpdatedGroupTotalUnreadSummaries[groupId] = summary
    }
    
    fileprivate func replaceChatListHole(groupId: PeerGroupId, index: MessageIndex, hole: ChatListHole?) {
        self.chatListTable.replaceHole(groupId: groupId, index: index, hole: hole, operations: &self.currentChatListOperations)
    }
    
    fileprivate func addChatListHole(groupId: PeerGroupId, hole: ChatListHole) {
        self.chatListTable.addHole(groupId: groupId, hole: hole, operations: &self.currentChatListOperations)
    }
    
    fileprivate func deleteMessages(_ messageIds: [MessageId], forEachMedia: ((Media) -> Void)?) {
        self.messageHistoryTable.removeMessages(messageIds, operationsByPeerId: &self.currentOperationsByPeerId, updatedMedia: &self.currentUpdatedMedia, unsentMessageOperations: &currentUnsentOperations, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations, globalTagsOperations: &self.currentGlobalTagsOperations, pendingActionsOperations: &self.currentPendingMessageActionsOperations, updatedMessageActionsSummaries: &self.currentUpdatedMessageActionsSummaries, updatedMessageTagSummaries: &self.currentUpdatedMessageTagSummaries, invalidateMessageTagSummaries: &self.currentInvalidateMessageTagSummaries, localTagsOperations: &self.currentLocalTagsOperations, timestampBasedMessageAttributesOperations: &self.currentTimestampBasedMessageAttributesOperations, forEachMedia: forEachMedia)
    }
    
    fileprivate func deleteMessagesInRange(peerId: PeerId, namespace: MessageId.Namespace, minId: MessageId.Id, maxId: MessageId.Id, forEachMedia: ((Media) -> Void)?) {
        self.messageHistoryTable.removeMessagesInRange(peerId: peerId, namespace: namespace, minId: minId, maxId: maxId, operationsByPeerId: &self.currentOperationsByPeerId, updatedMedia: &self.currentUpdatedMedia, unsentMessageOperations: &currentUnsentOperations, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations, globalTagsOperations: &self.currentGlobalTagsOperations, pendingActionsOperations: &self.currentPendingMessageActionsOperations, updatedMessageActionsSummaries: &self.currentUpdatedMessageActionsSummaries, updatedMessageTagSummaries: &self.currentUpdatedMessageTagSummaries, invalidateMessageTagSummaries: &self.currentInvalidateMessageTagSummaries, localTagsOperations: &self.currentLocalTagsOperations, timestampBasedMessageAttributesOperations: &self.currentTimestampBasedMessageAttributesOperations, forEachMedia: forEachMedia)
    }
    
    fileprivate func withAllMessages(peerId: PeerId, namespace: MessageId.Namespace?, _ f: (Message) -> Bool) {
        for index in self.messageHistoryTable.allMessageIndices(peerId: peerId, namespace: namespace) {
            if let message = self.messageHistoryTable.getMessage(index) {
                if !f(self.renderIntermediateMessage(message)) {
                    break
                }
            } else {
                assertionFailure()
            }
        }
    }
    
    fileprivate func clearHistory(transaction: Transaction, _ peerId: PeerId, threadId: Int64?, minTimestamp: Int32?, maxTimestamp: Int32?, namespaces: MessageIdNamespaces, forEachMedia: ((Media) -> Void)?) {
        // What a cleared thread's fills saw is gone from the store: its fill mark no longer says what is stored below it.
        self.messageHistoryMetadataTable.removeThreadFillMarks(peerId: peerId, threadId: threadId)
        // A clear claims nothing (P3 of the C4a.2 plan, D18 of the proved-store design): in each namespace it names that
        // keeps holes it holes where it deletes, before its rows go (a thread's holes start above no mark now). A clear
        // naming none (scheduled messages, a secret chat) writes nothing to the index. The interactive clear of a whole
        // chat, which claims its history under the `deleteHistory` law, is `clearHistoryToTop`.
        let holeNamespaces = Set((self.seedConfiguration.messageHoles[peerId.namespace] ?? [:]).keys.filter { namespaces.contains($0) })
        let wholeChat = threadId == nil && (minTimestamp == nil || maxTimestamp == nil)
        let beforeRemoving: ([MessageIndex]) -> Void = { indices in
            self.holeClearedHistory(transaction: transaction, peerId: peerId, threadId: threadId, wholeChat: wholeChat, namespaces: holeNamespaces, indices: indices)
        }
        if let minTimestamp = minTimestamp, let maxTimestamp = maxTimestamp {
            self.messageHistoryTable.clearHistoryInRange(peerId: peerId, threadId: threadId, minTimestamp: minTimestamp, maxTimestamp: maxTimestamp, namespaces: namespaces, operationsByPeerId: &self.currentOperationsByPeerId, updatedMedia: &self.currentUpdatedMedia, unsentMessageOperations: &currentUnsentOperations, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations, globalTagsOperations: &self.currentGlobalTagsOperations, pendingActionsOperations: &self.currentPendingMessageActionsOperations, updatedMessageActionsSummaries: &self.currentUpdatedMessageActionsSummaries, updatedMessageTagSummaries: &self.currentUpdatedMessageTagSummaries, invalidateMessageTagSummaries: &self.currentInvalidateMessageTagSummaries, localTagsOperations: &self.currentLocalTagsOperations, timestampBasedMessageAttributesOperations: &self.currentTimestampBasedMessageAttributesOperations, forEachMedia: forEachMedia, beforeRemoving: beforeRemoving)
        } else {
            self.messageHistoryTable.clearHistory(peerId: peerId, threadId: threadId, namespaces: namespaces, operationsByPeerId: &self.currentOperationsByPeerId, updatedMedia: &self.currentUpdatedMedia, unsentMessageOperations: &currentUnsentOperations, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations, globalTagsOperations: &self.currentGlobalTagsOperations, pendingActionsOperations: &self.currentPendingMessageActionsOperations, updatedMessageActionsSummaries: &self.currentUpdatedMessageActionsSummaries, updatedMessageTagSummaries: &self.currentUpdatedMessageTagSummaries, invalidateMessageTagSummaries: &self.currentInvalidateMessageTagSummaries, localTagsOperations: &self.currentLocalTagsOperations, timestampBasedMessageAttributesOperations: &self.currentTimestampBasedMessageAttributesOperations, forEachMedia: forEachMedia, beforeRemoving: beforeRemoving)
        }
    }

    /// A clear's holes, before its rows go (`indices`): a whole chat's `[1, hi]` in every space (`addHoleInEverySpace`,
    /// `hi` the higher of the anchor and the newest id it deletes), the anchor kept; a thread's or a date range's
    /// `[lo, hi]` of the ids it deletes in each space each of them lay in (`addHoleBelow`'s fan-out). Under `.lean` a
    /// whole chat's and a thread's are the Lean index's clear; a whole chat's by dates has no decision.
    private func holeClearedHistory(transaction: Transaction, peerId: PeerId, threadId: Int64?, wholeChat: Bool, namespaces: Set<MessageId.Namespace>, indices: [MessageIndex]) {
        for namespace in namespaces.sorted() {
            if (wholeChat || threadId != nil) && self.leanIndexDecides(peerId: peerId, namespace: namespace) {
                self.clearThroughLeanIndex(transaction: transaction, peerId: peerId, namespace: namespace, threadId: threadId, indices: indices)
                continue
            }
            var check: PostboxIndexCheck?
            if wholeChat || threadId != nil {
                check = self.beginIndexCheck(peerId: peerId, namespace: namespace) {
                    self.clearThroughLeanIndex(transaction: transaction, peerId: peerId, namespace: namespace, threadId: threadId, indices: indices)
                }
            }
            defer {
                self.endIndexCheck(check)
            }
            let ids = indices.filter { $0.id.namespace == namespace }.map { $0.id.id }
            if wholeChat {
                var hi = ids.max() ?? 0
                if case let .id(anchor)? = self.messageHistoryAnchor(transaction: transaction, peerId: peerId, namespace: namespace) {
                    hi = max(hi, anchor)
                }
                hi = min(hi, Int32.max - 1)
                if hi >= 1 {
                    self.addHoleInEverySpace(peerId: peerId, namespace: namespace, range: 1 ... hi)
                }
            } else if let lo = ids.min(), let hi = ids.max(), max(1, lo) <= min(Int32.max - 1, hi) {
                let range = max(1, lo) ... min(Int32.max - 1, hi)
                for index in indices where index.id.namespace == namespace {
                    guard let message = self.messageHistoryTable.getMessage(index) else {
                        continue
                    }
                    let rendered = self.renderIntermediateMessage(message)
                    self.addHoleBelow(peerId: peerId, namespace: namespace, tags: rendered.tags, threadId: rendered.threadId, attributes: rendered.attributes, range: range, skipping: nil)
                }
            }
        }
    }

    /// The interactive clear's removal (`clearHistoryToTop`): `range` out of every space's holes but a custom tag's: the
    /// main history's and its tags', every thread's with stored history or an initialized hole index (and its seeded tag
    /// spaces). A custom tag's spaces keep theirs, claiming less (the Lean history model's `clearTo`: it writes a custom
    /// space down on any fan-out over a message's spaces, where this table seeds one only when a hole of it is written).
    /// A space never written is one hole over every id, and stays so.
    private func removeHoleInEverySpace(peerId: PeerId, namespace: MessageId.Namespace, range: ClosedRange<MessageId.Id>) {
        self.messageHistoryHoleIndexTable.remove(peerId: peerId, namespace: namespace, space: .everywhere, range: range, operations: &self.currentPeerHoleOperations)
        self.removeHoleInEveryThread(peerId: peerId, namespace: namespace, range: range)
    }

    /// `removeHoleInEverySpace` outside the main table: every thread with stored history or an initialized hole index, its
    /// own space and its seeded tag spaces (the proved index's `removeWritten`).
    func removeHoleInEveryThread(peerId: PeerId, namespace: MessageId.Namespace, range: ClosedRange<MessageId.Id>) {
        let threadIds = self.messageHistoryThreadsTable.threadIds(peerId: peerId, namespace: namespace).union(self.messageHistoryMetadataTable.threadIdsWithInitializedHoleIndex(peerId: peerId))
        for threadId in threadIds.sorted() where self.seedConfiguration.messageThreadHoles(peerId.namespace, threadId)?.contains(namespace) ?? false {
            self.messageHistoryThreadHoleIndexTable.remove(peerId: peerId, threadId: threadId, namespace: namespace, space: .everywhere, range: range, operations: &self.currentPeerHoleOperations)
        }
    }

    fileprivate func clearHistoryToTop(transaction: Transaction, peerId: PeerId, namespace: MessageId.Namespace, top: MessageId.Id, forEachMedia: ((Media) -> Void)?) {
        // What the threads' fills saw is gone from the store.
        self.messageHistoryMetadataTable.removeThreadFillMarks(peerId: peerId, threadId: nil)
        self.messageHistoryTable.clearHistory(peerId: peerId, threadId: nil, namespaces: .just(Set([namespace])), operationsByPeerId: &self.currentOperationsByPeerId, updatedMedia: &self.currentUpdatedMedia, unsentMessageOperations: &currentUnsentOperations, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations, globalTagsOperations: &self.currentGlobalTagsOperations, pendingActionsOperations: &self.currentPendingMessageActionsOperations, updatedMessageActionsSummaries: &self.currentUpdatedMessageActionsSummaries, updatedMessageTagSummaries: &self.currentUpdatedMessageTagSummaries, invalidateMessageTagSummaries: &self.currentInvalidateMessageTagSummaries, localTagsOperations: &self.currentLocalTagsOperations, timestampBasedMessageAttributesOperations: &self.currentTimestampBasedMessageAttributesOperations, forEachMedia: forEachMedia)
        if self.leanIndexDecides(peerId: peerId, namespace: namespace) {
            if top >= 1 {
                self.deleteMessagesInRange(peerId: peerId, namespace: namespace, minId: 1, maxId: top, forEachMedia: forEachMedia)
            }
            self.clearToThroughLeanIndex(transaction: transaction, peerId: peerId, namespace: namespace, top: top)
            if top >= 1 {
                self.raiseMessageHistoryAnchor(peerId: peerId, namespace: namespace)
            }
            return
        }
        // The whole range as recently deleted (the owner's ruling on M6b's P2): a fill in flight can bring messages never
        // stored here, which must not be written under the cleared top. Nothing is left in it to remove.
        if top >= 1 {
            self.deleteMessagesInRange(peerId: peerId, namespace: namespace, minId: 1, maxId: top, forEachMedia: forEachMedia)
        }
        // Under `.checked` the anchor's write is the clear's, its raise after it a rule of its own.
        let check = self.beginIndexCheck(peerId: peerId, namespace: namespace) {
            self.clearToThroughLeanIndex(transaction: transaction, peerId: peerId, namespace: namespace, top: top)
        }
        var raises = false
        if top >= 1 {
            // Under the law the history up to the top is empty: every space's holes there go, the anchor rises to the top.
            self.removeHoleInEverySpace(peerId: peerId, namespace: namespace, range: 1 ... min(top, Int32.max - 1))
            if self.keepsMessageHistoryAnchor(peerId: peerId, namespace: namespace) {
                var reachesTop = false
                if case let .id(current)? = self.messageHistoryAnchor(transaction: transaction, peerId: peerId, namespace: namespace) {
                    reachesTop = current >= top
                }
                if !reachesTop {
                    // `setMessageHistoryAnchor(.id(top))`: the write, then its raise.
                    self.messageHistoryAnchorTable.set(peerId: peerId, namespace: namespace, anchor: .id(top))
                    raises = true
                }
            }
        }
        self.endIndexCheck(check)
        if raises {
            self.raiseMessageHistoryAnchor(peerId: peerId, namespace: namespace)
        }
    }

    fileprivate func removeAllMessagesWithAuthor(_ peerId: PeerId, authorId: PeerId, namespace: MessageId.Namespace, forEachMedia: ((Media) -> Void)?) {
        self.messageHistoryTable.removeAllMessagesWithAuthor(peerId: peerId, authorId: authorId, namespace: namespace, operationsByPeerId: &self.currentOperationsByPeerId, updatedMedia: &self.currentUpdatedMedia, unsentMessageOperations: &currentUnsentOperations, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations, globalTagsOperations: &self.currentGlobalTagsOperations, pendingActionsOperations: &self.currentPendingMessageActionsOperations, updatedMessageActionsSummaries: &self.currentUpdatedMessageActionsSummaries, updatedMessageTagSummaries: &self.currentUpdatedMessageTagSummaries, invalidateMessageTagSummaries: &self.currentInvalidateMessageTagSummaries, localTagsOperations: &self.currentLocalTagsOperations, timestampBasedMessageAttributesOperations: &self.currentTimestampBasedMessageAttributesOperations, forEachMedia: forEachMedia)
    }
    
    fileprivate func removeAllMessagesWithGlobalTag(tag: GlobalMessageTags) {
        self.messageHistoryTable.removeAllMessagesWithGlobalTag(tag: tag, operationsByPeerId: &self.currentOperationsByPeerId, updatedMedia: &self.currentUpdatedMedia, unsentMessageOperations: &currentUnsentOperations, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations, globalTagsOperations: &self.currentGlobalTagsOperations, pendingActionsOperations: &self.currentPendingMessageActionsOperations, updatedMessageActionsSummaries: &self.currentUpdatedMessageActionsSummaries, updatedMessageTagSummaries: &self.currentUpdatedMessageTagSummaries, invalidateMessageTagSummaries: &self.currentInvalidateMessageTagSummaries, localTagsOperations: &self.currentLocalTagsOperations, timestampBasedMessageAttributesOperations: &self.currentTimestampBasedMessageAttributesOperations, forEachMedia: { _ in })
    }
    
    fileprivate func removeAllMessagesWithForwardAuthor(_ peerId: PeerId, forwardAuthorId: PeerId, namespace: MessageId.Namespace, forEachMedia: ((Media) -> Void)?) {
        self.messageHistoryTable.removeAllMessagesWithForwardAuthor(peerId: peerId, forwardAuthorId: forwardAuthorId, namespace: namespace, operationsByPeerId: &self.currentOperationsByPeerId, updatedMedia: &self.currentUpdatedMedia, unsentMessageOperations: &currentUnsentOperations, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations, globalTagsOperations: &self.currentGlobalTagsOperations, pendingActionsOperations: &self.currentPendingMessageActionsOperations, updatedMessageActionsSummaries: &self.currentUpdatedMessageActionsSummaries, updatedMessageTagSummaries: &self.currentUpdatedMessageTagSummaries, invalidateMessageTagSummaries: &self.currentInvalidateMessageTagSummaries, localTagsOperations: &self.currentLocalTagsOperations, timestampBasedMessageAttributesOperations: &self.currentTimestampBasedMessageAttributesOperations, forEachMedia: forEachMedia)
    }
    
    fileprivate func resetIncomingReadStates(_ states: [PeerId: [MessageId.Namespace: PeerReadState]]) {
        self.messageHistoryTable.resetIncomingReadStates(states, operationsByPeerId: &self.currentOperationsByPeerId, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations)
    }
    
    fileprivate func setNeedsIncomingReadStateSynchronization(_ peerId: PeerId) {
        self.synchronizeReadStateTable.set(peerId, operation: .Validate, operations: &self.currentUpdatedSynchronizeReadStateOperations)
    }
    
    fileprivate func confirmSynchronizedIncomingReadState(_ peerId: PeerId) {
        self.synchronizeReadStateTable.set(peerId, operation: nil, operations: &self.currentUpdatedSynchronizeReadStateOperations)
    }
    
    fileprivate func getIncomingReadStateSynchronizationOperation(_ peerId: PeerId) -> PeerReadStateSynchronizationOperation? {
        return self.synchronizeReadStateTable.get(peerId, getCombinedPeerReadState: { peerId in
            return self.readStateTable.getCombinedState(peerId)
        })
    }
    
    fileprivate func setNeedsIncomingReadStatePush(_ peerId: PeerId, thenSync: Bool) {
        self.synchronizeReadStateTable.set(peerId, operation: .Push(state: self.readStateTable.getCombinedState(peerId), thenSync: thenSync), operations: &self.currentUpdatedSynchronizeReadStateOperations)
    }
    
    fileprivate func applyIncomingReadMaxId(_ messageId: MessageId) {
        self.messageHistoryTable.applyIncomingReadMaxId(messageId, operationsByPeerId: &self.currentOperationsByPeerId, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations)
    }
    
    fileprivate func applyOutgoingReadMaxId(_ messageId: MessageId) {
        self.messageHistoryTable.applyOutgoingReadMaxId(messageId, operationsByPeerId: &self.currentOperationsByPeerId, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations)
    }
    
    fileprivate func applyInteractiveReadMaxIndex(messageIndex: MessageIndex) -> [MessageId] {
        let peerIds = self.peerIdsForLocation(.peer(peerId: messageIndex.id.peerId, threadId: nil), ignoreRelatedChats: false)
        switch peerIds {
        case let .associated(_, messageId):
            if let messageId = messageId, let readState = self.readStateTable.getCombinedState(messageId.peerId), readState.count != 0 {
                if let topMessage = self.messageHistoryTable.topMessage(peerId: messageId.peerId) {
                    let _ = self.messageHistoryTable.applyInteractiveMaxReadIndex(postbox: self, messageIndex: topMessage.index, operationsByPeerId: &self.currentOperationsByPeerId, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations)
                }
            }
        default:
            break
        }
        let initialCombinedStates = self.readStateTable.getCombinedState(messageIndex.id.peerId)
        var resultIds = self.messageHistoryTable.applyInteractiveMaxReadIndex(postbox: self, messageIndex: messageIndex, operationsByPeerId: &self.currentOperationsByPeerId, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations)
        if let states = initialCombinedStates?.states {
            for (namespace, state) in states {
                if namespace != messageIndex.id.namespace && state.count != 0 {
                    if let item = self.messageHistoryTable.fetch(peerId: messageIndex.id.peerId, namespace: namespace, tag: nil, customTag: nil, threadId: nil, from: MessageIndex(id: MessageId(peerId: messageIndex.id.peerId, namespace: namespace, id: 1), timestamp: messageIndex.timestamp), includeFrom: true, to: MessageIndex.lowerBound(peerId: messageIndex.id.peerId, namespace: namespace), ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), limit: 1).first {
                        resultIds.append(contentsOf:  self.messageHistoryTable.applyInteractiveMaxReadIndex(postbox: self, messageIndex: item.index, operationsByPeerId: &self.currentOperationsByPeerId, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations))
                    }
                }
            }
        }
        
        return resultIds
    }
    
    func applyMarkUnread(peerId: PeerId, namespace: MessageId.Namespace, value: Bool, interactive: Bool) {
        if let combinedState = self.readStateTable.applyInteractiveMarkUnread(peerId: peerId, namespace: namespace, value: value) {
            if self.currentOperationsByPeerId[peerId] == nil {
                self.currentOperationsByPeerId[peerId] = []
            }
            self.currentOperationsByPeerId[peerId]!.append(.UpdateReadState(peerId, combinedState))
            if interactive {
                self.synchronizeReadStateTable.set(peerId, operation: .Push(state: self.readStateTable.getCombinedState(peerId), thenSync: false), operations: &self.currentUpdatedSynchronizeReadStateOperations)
            }
        }
    }
    
    fileprivate func applyOutgoingReadMaxIndex(_ messageIndex: MessageIndex) -> [MessageId] {
        return self.messageHistoryTable.applyOutgoingReadMaxIndex(messageIndex, operationsByPeerId: &self.currentOperationsByPeerId, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations)
    }
    
    fileprivate func resetPeerGroupSummary(groupId: PeerGroupId, namespace: MessageId.Namespace, summary: PeerGroupUnreadCountersSummary) {
        var combinedSummary = self.groupMessageStatsTable.get(groupId: groupId)
        if combinedSummary.namespaces[namespace] != summary {
            combinedSummary.namespaces[namespace] = summary
            self.groupMessageStatsTable.set(groupId: groupId, summary: combinedSummary)
            self.currentUpdatedGroupTotalUnreadSummaries[groupId] = combinedSummary
        }
    }
    
    fileprivate func setNeedsPeerGroupMessageStatsSynchronization(groupId: PeerGroupId, namespace: MessageId.Namespace) {
        self.synchronizeGroupMessageStatsTable.set(groupId: groupId, namespace: namespace, needsValidation: true, operations: &self.currentUpdatedGroupSummarySynchronizeOperations)
    }
    
    fileprivate func confirmSynchronizedPeerGroupMessageStats(groupId: PeerGroupId, namespace: MessageId.Namespace) {
        self.synchronizeGroupMessageStatsTable.set(groupId: groupId, namespace: namespace, needsValidation: false, operations: &self.currentUpdatedGroupSummarySynchronizeOperations)
    }
    
    fileprivate func getAllStorySubscriptions(key: PostboxStorySubscriptionsKey) -> (state: CodableEntry?, peerIds: [PeerId]) {
        return (
            self.storyGeneralStatesTable.get(key: .subscriptions(key)),
            self.storySubscriptionsTable.getAll(subscriptionsKey: key)
        )
    }
    
    fileprivate func storySubscriptionsContains(key: PostboxStorySubscriptionsKey, peerId: PeerId) -> Bool {
        return self.storySubscriptionsTable.contains(subscriptionsKey: key, peerId: peerId)
    }
    
    fileprivate func replaceAllStorySubscriptions(key: PostboxStorySubscriptionsKey, state: CodableEntry?, peerIds: [PeerId]) {
        self.storyGeneralStatesTable.set(key: .subscriptions(key), value: state, events: &self.currentStoryGeneralStatesEvents)
        self.storySubscriptionsTable.replaceAll(subscriptionsKey: key, peerIds: peerIds, events: &self.currentStorySubscriptionsEvents)
    }
    
    fileprivate func getLocalStoryState() -> CodableEntry? {
        return self.storyGeneralStatesTable.get(key: .local)
    }
    
    fileprivate func getSubscriptionsStoriesState(key: PostboxStorySubscriptionsKey) -> CodableEntry? {
        return self.storyGeneralStatesTable.get(key: .subscriptions(key))
    }
    
    fileprivate func setSubscriptionsStoriesState(key: PostboxStorySubscriptionsKey, state: CodableEntry?) {
        self.storyGeneralStatesTable.set(key: .subscriptions(key), value: state, events: &self.currentStoryGeneralStatesEvents)
    }
    
    fileprivate func setLocalStoryState(state: CodableEntry?) {
        self.storyGeneralStatesTable.set(key: .local, value: state, events: &self.currentStoryGeneralStatesEvents)
    }
    
    fileprivate func getPeerStoryState(peerId: PeerId) -> StoredStoryPeerState? {
        return self.storyPeerStatesTable.get(key: .peer(peerId))
    }
    
    fileprivate func setPeerStoryState(peerId: PeerId, state: StoredStoryPeerState?) {
        self.storyPeerStatesTable.set(key: .peer(peerId), value: state, events: &self.currentStoryPeerStatesEvents)
    }
    
    fileprivate func setStoryItems(peerId: PeerId, items: [StoryItemsTableEntry]) {
        self.storyItemsTable.replace(peerId: peerId, entries: items, topItemTable: self.storyTopItemsTable, events: &self.currentStoryItemsEvents, topItemEvents: &self.currentStoryTopItemEvents)
        for item in items {
            self.storyTable.set(id: StoryId(peerId: peerId, id: item.id), value: item.value, events: &self.currentStoryEvents)
        }
    }
    
    fileprivate func setStoryItemsInexactMaxId(peerId: PeerId, id: Int32, hasLiveItems: Bool) {
        if let value = self.storyTopItemsTable.get(peerId: peerId), value.id >= id {
        } else {
            self.storyTopItemsTable.set(peerId: peerId, entry: StoryTopItemsTable.Entry(id: id, isExact: false, hasLiveItems: hasLiveItems), events: &self.currentStoryTopItemEvents)
        }
    }
    
    fileprivate func clearStoryItemsInexactMaxId(peerId: PeerId) {
        if let value = self.storyTopItemsTable.get(peerId: peerId), !value.isExact {
            self.storyTopItemsTable.set(peerId: peerId, entry: nil, events: &self.currentStoryTopItemEvents)
        }
    }
    
    fileprivate func getStoryItems(peerId: PeerId) -> [StoryItemsTableEntry] {
        return self.storyItemsTable.get(peerId: peerId)
    }
    
    fileprivate func getStory(id: StoryId) -> CodableEntry? {
        return self.storyTable.get(id: id)
    }
    
    fileprivate func setStory(id: StoryId, value: CodableEntry) {
        self.storyTable.set(id: id, value: value, events: &self.currentStoryEvents)
    }
    
    fileprivate func reindexSavedMessagesCustomTagsWithTagsIfNeeded(peerId: PeerId, threadId: Int64?, tag: MemoryBuffer) {
        let mappedTag = self.messageCustomTagIdTable.get(tag: tag)
        if !self.messageHistoryMetadataTable.isPeerCustomTagReindexed(peerId: peerId, threadId: threadId, tag: mappedTag) {
            let indices = self.messageCustomTagTable.laterIndices(threadId: threadId, tag: tag, peerId: peerId, namespace: 0, index: nil, includeFrom: false, count: 1000)
            for index in indices {
                if let message = self.messageHistoryTable.getMessage(index) {
                    for regularTag in message.tags {
                        if !self.messageCustomTagWithTagTable.entryExists(threadId: threadId, tag: tag, regularTag: regularTag.rawValue, index: index) {
                            self.messageCustomTagWithTagTable.add(threadId: threadId, tag: tag, regularTag: regularTag.rawValue, index: index, isNewlyAdded: true, updatedSummaries: &self.currentUpdatedMessageTagSummaries, invalidateSummaries: &self.currentInvalidateMessageTagSummaries)
                        }
                    }
                }
            }
            self.messageHistoryMetadataTable.setPeerCustomTagReindexed(peerId: peerId, threadId: threadId, tag: mappedTag)
        }
    }
    
    fileprivate func markTypingDraftFinished(location: PeerAndThreadId, id: Int64, timestamp: Int32) {
        let now = CFAbsoluteTimeGetCurrent()
        for (key, ids) in self.finishedTypingDraftIds {
            let current = ids.filter { now - $0.value.recordedAt < PostboxImpl.finishedTypingDraftLifetime }
            self.finishedTypingDraftIds[key] = current.isEmpty ? nil : current
        }
        let endedAt = max(timestamp, self.finishedTypingDraftIds[location]?[id]?.endedAt ?? timestamp)
        self.finishedTypingDraftIds[location, default: [:]][id] = (endedAt, now)
    }

    fileprivate func isTypingDraftFinished(location: PeerAndThreadId, id: Int64, timestamp: Int32) -> Bool {
        guard let finished = self.finishedTypingDraftIds[location]?[id] else {
            return false
        }
        return timestamp <= finished.endedAt && CFAbsoluteTimeGetCurrent() - finished.recordedAt < PostboxImpl.finishedTypingDraftLifetime
    }

    fileprivate func combineTypingDrafts(locations: Set<PeerAndThreadId>, update: (PeerAndThreadId, (id: Int64, namespace: MessageId.Namespace, threadId: Int64?, authorId: PeerId, timestamp: Int32, text: String, attributes: [MessageAttribute], isStopped: Bool)?) -> (id: Int64, namespace: MessageId.Namespace, threadId: Int64?, authorId: PeerId, timestamp: Int32, text: String, attributes: [MessageAttribute], isStopped: Bool)?) {
        for location in locations {
            var updated: (id: Int64, namespace: MessageId.Namespace, threadId: Int64?, authorId: PeerId, timestamp: Int32, text: String, attributes: [MessageAttribute], isStopped: Bool)?
            let current = self.currentTypingDrafts[location]
            if let current {
                updated = update(location, (current.id, current.namespace, current.threadId, current.authorId, current.timestamp, current.text, current.attributes, current.isStopped))
            } else {
                updated = update(location, nil)
            }
            if let updated {
                let stableId: UInt32
                let stableVersion: UInt32
                if let current, current.id == updated.id {
                    stableId = current.stableId
                    stableVersion = 100000 + current.stableVersion + 1
                } else {
                    stableId = self.messageHistoryMetadataTable.getNextStableMessageIndexId()
                    stableVersion = 100000
                }
                let mappedDraft = TypingDraft(id: updated.id, namespace: updated.namespace, stableId: stableId, stableVersion: stableVersion, threadId: updated.threadId, authorId: updated.authorId, timestamp: updated.timestamp, text: updated.text, attributes: updated.attributes, isStopped: updated.isStopped, addedAtTimestamp: CFAbsoluteTimeGetCurrent())
                if self.currentTypingDrafts[location] != mappedDraft {
                    self.currentTypingDrafts[location] = mappedDraft
                    self.currentUpdatedTypingDrafts[location] = TypingDraftUpdate(value: mappedDraft)
                }
            } else if self.currentTypingDrafts[location] != nil {
                self.currentTypingDrafts.removeValue(forKey: location)
                self.currentUpdatedTypingDrafts[location] = TypingDraftUpdate(value: nil)
            }
        }
    }
    
    private func restartTypingDraftExpirationTimerIfNeeded() {
        let expirationTimeout: Double = 20.0
        
        var nextTypingDraftExpirationTimestamp: Double?
        for (_, draft) in self.currentTypingDrafts {
            if draft.isStopped {
                continue
            }
            if let nextTypingDraftExpirationTimestampValue = nextTypingDraftExpirationTimestamp {
                nextTypingDraftExpirationTimestamp = min(draft.addedAtTimestamp + expirationTimeout, nextTypingDraftExpirationTimestampValue)
            } else {
                nextTypingDraftExpirationTimestamp = draft.addedAtTimestamp + expirationTimeout
            }
        }
        
        if let nextTypingDraftExpirationTimestamp {
            if self.nextTypingDraftExpirationTimer == nil || nextTypingDraftExpirationTimestamp != self.nextTypingDraftExpirationTimestamp {
                let timeout = nextTypingDraftExpirationTimestamp - CFAbsoluteTimeGetCurrent()
                
                self.nextTypingDraftExpirationTimer?.invalidate()
                self.nextTypingDraftExpirationTimer = SwiftSignalKit.Timer(timeout: max(0.0, timeout), repeat: false, completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    // The timer has fired and is spent. Drop it *before* the sweep runs, so
                    // that the rearm at the end of processTypingDraftExpirations (and the
                    // commit-path rearm) both see "nothing armed" and arm a new one. Leaving
                    // a fired timer in place here would let it masquerade as armed and
                    // suppress its own replacement.
                    self.nextTypingDraftExpirationTimer = nil
                    self.nextTypingDraftExpirationTimestamp = nil

                    let _ = self.transaction { _ in
                        self.processTypingDraftExpirations(expirationTimeout: expirationTimeout)
                    }.startStandalone()
                }, queue: self.queue)
                self.nextTypingDraftExpirationTimer?.start()
                self.nextTypingDraftExpirationTimestamp = nextTypingDraftExpirationTimestamp
            }
        } else {
            self.nextTypingDraftExpirationTimestamp = nil
            if let nextTypingDraftExpirationTimer = self.nextTypingDraftExpirationTimer {
                self.nextTypingDraftExpirationTimer = nil
                nextTypingDraftExpirationTimer.invalidate()
            }
        }
    }
    
    private func processTypingDraftExpirations(expirationTimeout: Double) {
        let timestamp = CFAbsoluteTimeGetCurrent()
        var removedKeys: [PeerAndThreadId] = []
        for (key, draft) in self.currentTypingDrafts {
            if draft.isStopped {
                continue
            }
            if timestamp - draft.addedAtTimestamp >= expirationTimeout {
                removedKeys.append(key)
            }
        }
        if !removedKeys.isEmpty {
            for key in removedKeys {
                self.currentTypingDrafts.removeValue(forKey: key)
                self.currentUpdatedTypingDrafts[key] = TypingDraftUpdate(value: nil)
            }
        }
        // Unconditional: the completion block cleared the armed timer, and a wakeup that
        // landed a hair early removes nothing — so the commit-path rearm (gated on
        // currentUpdatedTypingDrafts being non-empty) would not fire and nothing would be
        // armed at all.
        self.restartTypingDraftExpirationTimerIfNeeded()
    }
    
    func renderIntermediateMessage(_ message: IntermediateMessage) -> Message {
        let renderedMessage = self.messageHistoryTable.renderMessage(message, peerTable: self.peerTable, threadIndexTable: self.messageHistoryThreadIndexTable, storyTable: self.storyTable)
        
        return renderedMessage
    }
    
    private func afterBegin(transaction: Transaction) {
        let currentTransactionStateVersion = self.metadataTable.transactionStateVersion()
        if currentTransactionStateVersion != self.transactionStateVersion {
            self.externalCommitSequence += 1
            self.valueBox.reloadTables()
            for table in self.tables {
                table.clearMemoryCache()
            }
            self.viewTracker.refreshViewsDueToExternalTransaction(postbox: self, currentTransaction: transaction, fetchUnsentMessageIds: {
                return self.messageHistoryUnsentTable.get()
            }, fetchSynchronizePeerReadStateOperations: {
                return self.synchronizeReadStateTable.get(getCombinedPeerReadState: { peerId in
                    return self.readStateTable.getCombinedState(peerId)
                })
            })
            self.transactionStateVersion = currentTransactionStateVersion
            
            self.masterClientId.set(.single(self.metadataTable.masterClientId()))
        }
    }
    
    private func beforeCommit(currentTransaction: Transaction) -> (updatedTransactionStateVersion: Int64?, updatedMasterClientId: Int64?) {
        self.chatListTable.replay(postbox: self, historyOperationsByPeerId: self.currentOperationsByPeerId, updatedPeerChatListEmbeddedStates: self.currentUpdatedPeerChatListEmbeddedStates, updatedPeerCachedData: self.currentUpdatedCachedPeerData, updatedChatListInclusions: self.currentUpdatedChatListInclusions, messageHistoryTable: self.messageHistoryTable, peerChatInterfaceStateTable: self.peerChatInterfaceStateTable, operations: &self.currentChatListOperations)
        
        self.peerChatTopTaggedMessageIdsTable.replay(historyOperationsByPeerId: self.currentOperationsByPeerId)
        
        let alteredInitialPeerCombinedReadStates = self.readStateTable.transactionAlteredInitialPeerCombinedReadStates()
        var updatedPeers = self.peerTable.transactionUpdatedPeers(contactsTable: self.contactsTable)
        let updatedContacts = self.contactsTable.transactionUpdatedPeers()
        if !updatedContacts.isEmpty {
            var updatedPeerIdToIndex: [PeerId: Int] = [:]
            var index = 0
            for (_, peer) in updatedPeers {
                updatedPeerIdToIndex[peer.0.id] = index
                index += 1
            }
            for (peerId, change) in updatedContacts {
                if let index = updatedPeerIdToIndex[peerId] {
                    if let (peer, _) = updatedPeers[index].0 {
                        updatedPeers[index].0 = (peer, change.0)
                    }
                    updatedPeers[index].1 = (updatedPeers[index].1.0, change.1)
                } else if let peer = self.peerTable.get(peerId) {
                    updatedPeers.append(((peer, change.0), (peer, change.1)))
                }
                // A peer whose identity this one overrides (a secret chat) derives its summary
                // counter tag from this contact status, so it has to be re-tagged too -- nothing
                // else in this transaction reports it as updated.
                for associatedPeerId in self.reverseAssociatedPeerTable.get(peerId: peerId) {
                    guard let associatedPeer = self.peerTable.get(associatedPeerId), associatedPeer.associatedPeerOverridesIdentity else {
                        continue
                    }
                    if let index = updatedPeers.firstIndex(where: { $0.1.0.id == associatedPeerId }) {
                        if let (existingPeer, _) = updatedPeers[index].0 {
                            updatedPeers[index].0 = (existingPeer, change.0)
                        }
                        updatedPeers[index].1 = (updatedPeers[index].1.0, change.1)
                    } else {
                        updatedPeers.append(((associatedPeer, change.0), (associatedPeer, change.1)))
                    }
                }
            }
        }
        let updatedCachedPeerData = self.cachedPeerDataTable.transactionUpdatedPeers()
        let transactionParticipationInTotalUnreadCountUpdates = self.peerNotificationSettingsTable.transactionParticipationInTotalUnreadCountUpdates(postbox: self, transaction: currentTransaction)
        
        let updatedMessageThreadPeerIds = self.messageHistoryThreadIndexTable.replay(threadsTable: self.messageHistoryThreadsTable, namespaces: self.seedConfiguration.chatMessagesNamespaces, updatedIds: self.messageHistoryThreadsTable.updatedIds)
        let updatedPeerThreadInfos = Set(self.messageHistoryThreadIndexTable.updatedInfoItems.keys)
        let alteredInitialPeerThreadsSummaries = self.peerThreadsSummaryTable.update(peerIds: updatedMessageThreadPeerIds.union(self.currentUpdatedPeerThreadCombinedStates), indexTable: self.messageHistoryThreadIndexTable, combinedStateTable: self.peerThreadCombinedStateTable, tagsSummaryTable: self.messageHistoryTagsSummaryTable)
        
        self.chatListIndexTable.commitWithTransaction(
            postbox: self,
            currentTransaction: currentTransaction,
            alteredInitialPeerCombinedReadStates: alteredInitialPeerCombinedReadStates,
            updatedPeers: updatedPeers,
            updatedCachedPeerData: updatedCachedPeerData,
            transactionParticipationInTotalUnreadCountUpdates: transactionParticipationInTotalUnreadCountUpdates,
            alteredInitialPeerThreadsSummaries: alteredInitialPeerThreadsSummaries,
            updatedTotalUnreadStates: &self.currentUpdatedTotalUnreadStates,
            updatedGroupTotalUnreadSummaries: &self.currentUpdatedGroupTotalUnreadSummaries,
            currentUpdatedGroupSummarySynchronizeOperations: &self.currentUpdatedGroupSummarySynchronizeOperations
        )
        
        self.peerTable.commitDependentTables()
        
        if self.currentNeedsReindexUnreadCounters {
            self.reindexUnreadCounters(currentTransaction: currentTransaction)
        }
        
        let updatedPeerTimeoutAttributes = self.peerTimeoutPropertiesTable.hasUpdates
        
        self.messageCountersIndex.finishTransaction()
        let updatedMessageCounterStats = self.messageCountersIndex.takeUpdatedStats()
        self.messageCountersIndex.endTransaction()

        let transaction = PostboxTransaction(
            currentUpdatedState: self.currentUpdatedState,
            currentPeerHoleOperations: self.currentPeerHoleOperations,
            currentOperationsByPeerId: self.currentOperationsByPeerId,
            chatListOperations: self.currentChatListOperations,
            currentUpdatedChatListInclusions: self.currentUpdatedChatListInclusions,
            currentUpdatedPeers: self.currentUpdatedPeers,
            currentUpdatedPeerNotificationSettings: self.currentUpdatedPeerNotificationSettings,
            currentUpdatedPeerNotificationBehaviorTimestamps: self.currentUpdatedPeerNotificationBehaviorTimestamps,
            currentUpdatedCachedPeerData: self.currentUpdatedCachedPeerData,
            currentUpdatedPeerPresences: currentUpdatedPeerPresences,
            currentUpdatedPeerChatListEmbeddedStates: self.currentUpdatedPeerChatListEmbeddedStates,
            currentUpdatedTotalUnreadStates: self.currentUpdatedTotalUnreadStates,
            currentUpdatedTotalUnreadSummaries: self.currentUpdatedGroupTotalUnreadSummaries,
            alteredInitialPeerCombinedReadStates: alteredInitialPeerCombinedReadStates,
            currentPeerMergedOperationLogOperations: self.currentPeerMergedOperationLogOperations,
            currentTimestampBasedMessageAttributesOperations: self.currentTimestampBasedMessageAttributesOperations,
            unsentMessageOperations: self.currentUnsentOperations,
            updatedSynchronizePeerReadStateOperations: self.currentUpdatedSynchronizeReadStateOperations,
            currentUpdatedGroupSummarySynchronizeOperations: self.currentUpdatedGroupSummarySynchronizeOperations,
            currentPreferencesOperations: self.currentPreferencesOperations,
            currentOrderedItemListOperations: self.currentOrderedItemListOperations,
            currentItemCollectionItemsOperations: self.currentItemCollectionItemsOperations,
            currentItemCollectionInfosOperations: self.currentItemCollectionInfosOperations,
            currentUpdatedPeerChatStates: self.currentUpdatedPeerChatStates,
            currentGlobalTagsOperations: self.currentGlobalTagsOperations,
            currentLocalTagsOperations: self.currentLocalTagsOperations,
            updatedMedia: self.currentUpdatedMedia,
            replaceRemoteContactCount: self.currentReplaceRemoteContactCount,
            replaceContactPeerIds: self.currentReplacedContactPeerIds,
            currentPendingMessageActionsOperations: self.currentPendingMessageActionsOperations,
            currentUpdatedMessageActionsSummaries: self.currentUpdatedMessageActionsSummaries,
            currentUpdatedMessageTagSummaries: self.currentUpdatedMessageTagSummaries,
            currentUpdatedMessageCounterStats: updatedMessageCounterStats,
            currentInvalidateMessageTagSummaries: self.currentInvalidateMessageTagSummaries,
            currentUpdatedPendingPeerNotificationSettings: self.currentUpdatedPendingPeerNotificationSettings,
            replacedAdditionalChatListItems: self.currentReplacedAdditionalChatListItems,
            updatedNoticeEntryKeys: self.currentUpdatedNoticeEntryKeys,
            updatedCacheEntryKeys: self.currentUpdatedCacheEntryKeys,
            currentUpdatedMasterClientId: currentUpdatedMasterClientId,
            updatedFailedMessagePeerIds: self.messageHistoryFailedTable.updatedPeerIds,
            updatedFailedMessageIds: self.messageHistoryFailedTable.updatedMessageIds,
            updatedGlobalNotificationSettings: self.currentNeedsReindexUnreadCounters,
            updatedPeerTimeoutAttributes: updatedPeerTimeoutAttributes,
            updatedMessageThreadPeerIds: updatedMessageThreadPeerIds,
            updatedPeerThreadCombinedStates: self.currentUpdatedPeerThreadCombinedStates,
            updatedPeerThreadsSummaries: Set(alteredInitialPeerThreadsSummaries.keys),
            updatedPeerThreadInfos: updatedPeerThreadInfos,
            updatedPinnedThreads: self.currentUpdatedPinnedThreads,
            updatedHiddenPeerIds: self.currentUpdatedHiddenPeerIds,
            storyGeneralStatesEvents: self.currentStoryGeneralStatesEvents,
            storyPeerStatesEvents: self.currentStoryPeerStatesEvents,
            storySubscriptionsEvents: self.currentStorySubscriptionsEvents,
            storyItemsEvents: self.currentStoryItemsEvents,
            currentStoryTopItemEvents: self.currentStoryTopItemEvents,
            storyEvents: self.currentStoryEvents,
            updatedTypingDrafts: self.currentUpdatedTypingDrafts
        )
        var updatedTransactionState: Int64?
        var updatedMasterClientId: Int64?
        if !transaction.isEmpty {
            self.viewTracker.updateViews(postbox: self, currentTransaction: currentTransaction, transaction: transaction)
            self.transactionStateVersion = self.metadataTable.incrementTransactionStateVersion()
            updatedTransactionState = self.transactionStateVersion
            
            if let currentUpdatedMasterClientId = self.currentUpdatedMasterClientId {
                self.metadataTable.setMasterClientId(currentUpdatedMasterClientId)
                updatedMasterClientId = currentUpdatedMasterClientId
            }
        }
        
        self.currentPeerHoleOperations.removeAll()
        self.currentOperationsByPeerId.removeAll()
        self.currentUpdatedChatListInclusions.removeAll()
        self.currentUpdatedPeers.removeAll()
        self.currentChatListOperations.removeAll()
        self.currentUpdatedChatListInclusions.removeAll()
        self.currentUnsentOperations.removeAll()
        self.currentUpdatedSynchronizeReadStateOperations.removeAll()
        self.currentUpdatedGroupSummarySynchronizeOperations.removeAll()
        self.currentGlobalTagsOperations.removeAll()
        self.currentLocalTagsOperations.removeAll()
        self.currentUpdatedMedia.removeAll()
        self.currentReplaceRemoteContactCount = nil
        self.currentReplacedContactPeerIds = nil
        self.currentReplacedAdditionalChatListItems = nil
        self.currentUpdatedNoticeEntryKeys.removeAll()
        self.currentUpdatedCacheEntryKeys.removeAll()
        self.currentUpdatedPeerThreadCombinedStates.removeAll()
        self.currentUpdatedMasterClientId = nil
        self.currentUpdatedPeerNotificationSettings.removeAll()
        self.currentUpdatedPeerNotificationBehaviorTimestamps.removeAll()
        self.currentUpdatedCachedPeerData.removeAll()
        self.currentUpdatedPeerPresences.removeAll()
        self.currentUpdatedPeerChatListEmbeddedStates.removeAll()
        self.currentUpdatedTotalUnreadStates.removeAll()
        self.currentUpdatedGroupTotalUnreadSummaries.removeAll()
        self.currentPeerMergedOperationLogOperations.removeAll()
        self.currentTimestampBasedMessageAttributesOperations.removeAll()
        self.currentPreferencesOperations.removeAll()
        self.currentOrderedItemListOperations.removeAll()
        self.currentItemCollectionItemsOperations.removeAll()
        self.currentItemCollectionInfosOperations.removeAll()
        self.currentUpdatedPeerChatStates.removeAll()
        self.currentPendingMessageActionsOperations.removeAll()
        self.currentUpdatedMessageActionsSummaries.removeAll()
        self.currentUpdatedMessageTagSummaries.removeAll()
        self.currentInvalidateMessageTagSummaries.removeAll()
        self.currentUpdatedPendingPeerNotificationSettings.removeAll()
        self.currentGroupIdsWithUpdatedReadStats.removeAll()
        self.currentUpdatedPinnedThreads.removeAll()
        self.currentUpdatedHiddenPeerIds = false
        self.currentNeedsReindexUnreadCounters = false
        self.currentStoryGeneralStatesEvents.removeAll()
        self.currentStoryPeerStatesEvents.removeAll()
        self.currentStorySubscriptionsEvents.removeAll()
        self.currentStoryItemsEvents.removeAll()
        self.currentStoryTopItemEvents.removeAll()
        self.currentStoryEvents.removeAll()
        
        if !self.currentUpdatedTypingDrafts.isEmpty {
            self.currentUpdatedTypingDrafts.removeAll()
            
            self.restartTypingDraftExpirationTimerIfNeeded()
        }
        
        for table in self.tables {
            table.beforeCommit()
        }
        
        return (updatedTransactionState, updatedMasterClientId)
    }
    
    fileprivate func messageIdsForGlobalIds(_ ids: [Int32]) -> [MessageId] {
        var result: [MessageId] = []
        for globalId in ids {
            if let id = self.globalMessageIdsTable.get(globalId) {
                result.append(id)
            }
        }
        return result
    }
    fileprivate func failedMessageIds(for peerId: PeerId) -> [MessageId] {
        return self.messageHistoryFailedTable.get(peerId: peerId)
    }
    
    fileprivate func allUnsentAndFailedMessageIds() -> [MessageId] {
        return Array(Set(self.messageHistoryUnsentTable.get()).union(self.messageHistoryFailedTable.getAll()))
    }
    
    fileprivate func messageIdForGloballyUniqueMessageId(peerId: PeerId, id: Int64) -> MessageId? {
        return self.globallyUniqueMessageIdsTable.get(peerId: peerId, globallyUniqueId: id)
    }
    
    fileprivate func updatePeers(_ peers: [Peer], update: (Peer?, Peer) -> Peer?) {
        for peer in peers {
            let currentPeer = self.peerTable.get(peer.id)
            if let updatedPeer = update(currentPeer, peer) {
                self.peerTable.set(updatedPeer)
                self.currentUpdatedPeers[updatedPeer.id] = updatedPeer
                var previousIndexNameWasEmpty = true
                
                if let currentPeer = currentPeer {
                    if !currentPeer.indexName.isEmpty {
                        previousIndexNameWasEmpty = false
                    }
                }
                
                let indexNameIsEmpty = updatedPeer.indexName.isEmpty
                
                if !previousIndexNameWasEmpty || !indexNameIsEmpty {
                    if currentPeer?.indexName != updatedPeer.indexName {
                        self.peerNameIndexTable.markPeerNameUpdated(peerId: peer.id, name: updatedPeer.indexName)
                        for reverseAssociatedPeerId in self.reverseAssociatedPeerTable.get(peerId: peer.id) {
                            self.peerNameIndexTable.markPeerNameUpdated(peerId: reverseAssociatedPeerId, name: updatedPeer.indexName)
                        }
                    }
                }
            }
        }
    }
    
    func getTopPeerMessageIndex(peerId: PeerId, namespace: MessageId.Namespace) -> MessageIndex? {
        if let index = self.messageHistoryTable.topIndexEntry(peerId: peerId, namespace: namespace) {
            return index
        } else {
            return nil
        }
    }

    fileprivate func getTopPeerMessageIndex(peerId: PeerId) -> MessageIndex? {
        var indices: [MessageIndex] = []
        for namespace in self.messageHistoryIndexTable.existingNamespaces(peerId: peerId) where self.seedConfiguration.chatMessagesNamespaces.contains(namespace) {
            if let index = self.messageHistoryTable.topIndexEntry(peerId: peerId, namespace: namespace) {
                indices.append(index)
            }
        }
        return indices.max()
    }
    
    func getPeerChatListInclusion(_ id: PeerId) -> PeerChatListInclusion {
        if let inclusion = self.currentUpdatedChatListInclusions[id] {
            return inclusion
        } else {
            return self.chatListIndexTable.get(peerId: id).inclusion
        }
    }
    
    fileprivate func updatePeerChatListInclusion(_ id: PeerId, inclusion: PeerChatListInclusion) {
        self.chatListTable.updateInclusion(peerId: id, updatedChatListInclusions: &self.currentUpdatedChatListInclusions, { _ in
            return inclusion
        })
    }
    
    fileprivate func removeAllChatListEntries(groupId: PeerGroupId, exceptPeerNamespace: PeerId.Namespace) {
        self.chatListTable.removeAllEntries(groupId: groupId, exceptPeerNamespace: exceptPeerNamespace, operations: &self.currentChatListOperations)
    }
    
    fileprivate func getPinnedItemIds(groupId: PeerGroupId) -> [PinnedItemId] {
        var itemIds = self.chatListTable.getPinnedItemIds(groupId: groupId, messageHistoryTable: self.messageHistoryTable, peerChatInterfaceStateTable: self.peerChatInterfaceStateTable)
        for (peerId, inclusion) in self.currentUpdatedChatListInclusions {
            var found = false
            inner: for i in 0 ..< itemIds.count {
                if case .peer(peerId) = itemIds[i].id {
                    found = true
                    switch inclusion {
                        case let .ifHasMessagesOrOneOf(updatedGroupId, pinningIndex, _):
                            if updatedGroupId != groupId || pinningIndex == nil {
                                itemIds.remove(at: i)
                            }
                        default:
                            itemIds.remove(at: i)
                    }
                    break inner
                }
            }
            if !found {
                switch inclusion {
                    case let .ifHasMessagesOrOneOf(updatedGroupId, pinningIndex, _):
                        if updatedGroupId == groupId, let pinningIndex = pinningIndex {
                            itemIds.append((.peer(peerId), Int(pinningIndex)))
                        }
                    default:
                        break
                }
            }
        }
        return itemIds.sorted(by: { $0.1 < $1.1 }).map({ $0.0 })
    }
    
    fileprivate func setPinnedItemIds(groupId: PeerGroupId, itemIds: [PinnedItemId]) {
        self.chatListTable.setPinnedItemIds(groupId: groupId, itemIds: itemIds, updatedChatListInclusions: &self.currentUpdatedChatListInclusions, messageHistoryTable: self.messageHistoryTable, peerChatInterfaceStateTable: self.peerChatInterfaceStateTable)
    }
    
    fileprivate func updateCurrentPeerNotificationSettings(_ notificationSettings: [PeerId: PeerNotificationSettings]) {
        for (peerId, settings) in notificationSettings {
            let previous: PeerNotificationSettings?
            if let (value, _) = self.currentUpdatedPeerNotificationSettings[peerId] {
                previous = value
            } else {
                previous = self.peerNotificationSettingsTable.getEffective(peerId)
            }
            if let updated = self.peerNotificationSettingsTable.setCurrent(id: peerId, settings: settings, updatedTimestamps: &self.currentUpdatedPeerNotificationBehaviorTimestamps) {
                self.currentUpdatedPeerNotificationSettings[peerId] = (previous, updated)
            }
        }
    }
    
    fileprivate func updatePendingPeerNotificationSettings(peerId: PeerId, settings: PeerNotificationSettings?) {
        let previous: PeerNotificationSettings?
        if let (value, _) = self.currentUpdatedPeerNotificationSettings[peerId] {
            previous = value
        } else {
            previous = self.peerNotificationSettingsTable.getEffective(peerId)
        }
        if let updated = self.peerNotificationSettingsTable.setPending(id: peerId, settings: settings, updatedSettings: &self.currentUpdatedPendingPeerNotificationSettings) {
            self.currentUpdatedPeerNotificationSettings[peerId] = (previous, updated)
        }
    }
    
    fileprivate func resetAllPeerNotificationSettings(_ notificationSettings: PeerNotificationSettings) {
        for (peerId, previous) in self.peerNotificationSettingsTable.resetAll(to: notificationSettings, updatedSettings: &self.currentUpdatedPendingPeerNotificationSettings, updatedTimestamps: &self.currentUpdatedPeerNotificationBehaviorTimestamps) {
            self.currentUpdatedPeerNotificationSettings[peerId] = (previous, notificationSettings)
        }
    }
    
    fileprivate func updatePeerCachedData(peerIds: Set<PeerId>, update: (PeerId, CachedPeerData?) -> CachedPeerData?) {
        for peerId in peerIds {
            let currentData = self.cachedPeerDataTable.get(peerId)
            if let updatedData = update(peerId, currentData) {
                self.cachedPeerDataTable.set(id: peerId, data: updatedData)
                self.currentUpdatedCachedPeerData[peerId] = (currentData, updatedData)
            }
        }
    }
    
    fileprivate func updatePeerPresences(presences: [PeerId: PeerPresence], merge: (PeerPresence, PeerPresence) -> PeerPresence) {
        for (peerId, presence) in presences {
            let updated: PeerPresence
            let shouldUpdate: Bool
            if let current = self.peerPresenceTable.get(peerId) {
                updated = merge(current, presence)
                shouldUpdate = !current.isEqual(to: updated)
            } else {
                updated = presence
                shouldUpdate = true
            }
            if shouldUpdate {
                self.peerPresenceTable.set(id: peerId, presence: updated)
                self.currentUpdatedPeerPresences[peerId] = updated
            }
        }
    }
    
    fileprivate func updatePeerPresence(peerId: PeerId, update: (PeerPresence) -> PeerPresence) {
        if let current = self.peerPresenceTable.get(peerId) {
            let updated = update(current)
            if !current.isEqual(to: updated) {
                self.peerPresenceTable.set(id: peerId, presence: updated)
                self.currentUpdatedPeerPresences[peerId] = updated
            }
        }
    }
    
    fileprivate func setPeerChatState(_ id: PeerId, state: PeerChatState) {
        self.peerChatStateTable.set(id, state: CodableEntry(legacyValue: state))
        self.currentUpdatedPeerChatStates.insert(id)
    }
    
    fileprivate func setPeerChatInterfaceState(_ id: PeerId, state: StoredPeerChatInterfaceState?) {
        let updatedState = state
        let (_, updatedEmbeddedState) = self.peerChatInterfaceStateTable.set(id, state: updatedState)
        if updatedEmbeddedState {
            self.currentUpdatedPeerChatListEmbeddedStates.insert(id)
        }
    }
    
    fileprivate func setPeerChatThreadInterfaceState(_ id: PeerId, threadId: Int64, state: StoredPeerChatInterfaceState?) {
        let updatedState = state
        let _ = self.peerChatThreadInterfaceStateTable.set(PeerChatThreadId(peerId: id, threadId: threadId), state: updatedState)
        self.currentUpdatedPeerChatListEmbeddedStates.insert(id)
    }
    
    fileprivate func replaceRemoteContactCount(_ count: Int32) {
        self.metadataTable.setRemoteContactCount(count)
        self.currentReplaceRemoteContactCount = count
    }
    
    fileprivate func replaceContactPeerIds(_ peerIds: Set<PeerId>) {
        self.contactsTable.replace(peerIds)
        
        self.currentReplacedContactPeerIds = peerIds
    }
    
    fileprivate func replaceAdditionalChatListItems(_ items: [AdditionalChatListItem]) {
        if self.additionalChatListItemsTable.set(items) {
            self.currentReplacedAdditionalChatListItems = items
        }
    }
    
    fileprivate func replaceRecentPeerIds(_ peerIds: [PeerId]) {
        self.peerRatingTable.replace(items: peerIds)
    }
    
    fileprivate func updateMessage(transaction: Transaction, id: MessageId, update: (Message) -> PostboxUpdateMessage) {
        if let index = self.messageHistoryIndexTable.getIndex(id), let intermediateMessage = self.messageHistoryTable.getMessage(index) {
            let message = self.renderIntermediateMessage(intermediateMessage)
            if case let .update(updatedMessage) = update(message) {
                self.messageHistoryTable.updateMessage(id, message: updatedMessage, operationsByPeerId: &self.currentOperationsByPeerId, updatedMedia: &self.currentUpdatedMedia, unsentMessageOperations: &self.currentUnsentOperations, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations, globalTagsOperations: &self.currentGlobalTagsOperations, pendingActionsOperations: &self.currentPendingMessageActionsOperations, updatedMessageActionsSummaries: &self.currentUpdatedMessageActionsSummaries, updatedMessageTagSummaries: &self.currentUpdatedMessageTagSummaries, invalidateMessageTagSummaries: &self.currentInvalidateMessageTagSummaries, localTagsOperations: &self.currentLocalTagsOperations, timestampBasedMessageAttributesOperations: &self.currentTimestampBasedMessageAttributesOperations)
                if case let .Id(updatedId) = updatedMessage.id, updatedId == id, updatedMessage.threadId == message.threadId {
                    self.retagHoles(transaction: transaction, id: id, threadId: message.threadId, tags: (message.tags, updatedMessage.tags), customTags: (self.seedConfiguration.customTagsFromAttributes(message.attributes), self.seedConfiguration.customTagsFromAttributes(updatedMessage.attributes)))
                }
                
                if let bag = self.installedStoreOrUpdateMessageActionsByPeerId[id.peerId] {
                    for f in bag.copyItems() {
                        f.addOrUpdate(messages: [updatedMessage], transaction: transaction)
                    }
                }
            }
        }
    }
    
    fileprivate func offsetPendingMessagesTimestamps(lowerBound: MessageId, excludeIds: Set<MessageId>, timestamp: Int32) {
        self.messageHistoryTable.offsetPendingMessagesTimestamps(lowerBound: lowerBound, excludeIds: excludeIds, timestamp: timestamp, operationsByPeerId: &self.currentOperationsByPeerId, updatedMedia: &self.currentUpdatedMedia, unsentMessageOperations: &self.currentUnsentOperations, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations, globalTagsOperations: &self.currentGlobalTagsOperations, pendingActionsOperations: &self.currentPendingMessageActionsOperations, updatedMessageActionsSummaries: &self.currentUpdatedMessageActionsSummaries, updatedMessageTagSummaries: &self.currentUpdatedMessageTagSummaries, invalidateMessageTagSummaries: &self.currentInvalidateMessageTagSummaries, localTagsOperations: &self.currentLocalTagsOperations, timestampBasedMessageAttributesOperations: &self.currentTimestampBasedMessageAttributesOperations)
    }
    
    fileprivate func updateMessageGroupingKeysAtomically(_ ids: [MessageId], groupingKey: Int64) {
        self.messageHistoryTable.updateMessageGroupingKeysAtomically(ids: ids, groupingKey: groupingKey, operationsByPeerId: &self.currentOperationsByPeerId, updatedMedia: &self.currentUpdatedMedia, unsentMessageOperations: &self.currentUnsentOperations, updatedPeerReadStateOperations: &self.currentUpdatedSynchronizeReadStateOperations, globalTagsOperations: &self.currentGlobalTagsOperations, pendingActionsOperations: &self.currentPendingMessageActionsOperations, updatedMessageActionsSummaries: &self.currentUpdatedMessageActionsSummaries, updatedMessageTagSummaries: &self.currentUpdatedMessageTagSummaries, invalidateMessageTagSummaries: &self.currentInvalidateMessageTagSummaries)
    }
    
    fileprivate func updateMedia(_ id: MediaId, update: Media?) -> Set<MessageIndex> {
        var updatedMessageIndices = Set<MessageIndex>()
        self.messageHistoryTable.updateMedia(id, media: update, operationsByPeerId: &self.currentOperationsByPeerId, updatedMedia: &self.currentUpdatedMedia, updatedMessageIndices: &updatedMessageIndices)
        return updatedMessageIndices
    }
    
    fileprivate func storeMediaIfNotPresent(media: Media) {
        self.messageHistoryTable.storeMediaIfNotPresent(media: media)
    }
    
    fileprivate func replaceItemCollections(namespace: ItemCollectionId.Namespace, itemCollections: [(ItemCollectionId, ItemCollectionInfo, [ItemCollectionItem])]) {
        var infos: [(ItemCollectionId, ItemCollectionInfo)] = []
        for (id, info, items) in itemCollections {
            infos.append((id, info))
            self.itemCollectionItemTable.replaceItems(collectionId: id, items: items)
            if self.currentItemCollectionItemsOperations[id] == nil {
                self.currentItemCollectionItemsOperations[id] = []
            }
            self.currentItemCollectionItemsOperations[id]!.append(.replaceItems)
        }
        self.itemCollectionInfoTable.replaceInfos(namespace: namespace, infos: infos)
        self.currentItemCollectionInfosOperations.append(.replaceInfos(namespace))
    }
    
    fileprivate func replaceItemCollectionInfos(namespace: ItemCollectionId.Namespace, itemCollectionInfos: [(ItemCollectionId, ItemCollectionInfo)]) {
        self.itemCollectionInfoTable.replaceInfos(namespace: namespace, infos: itemCollectionInfos)
        self.currentItemCollectionInfosOperations.append(.replaceInfos(namespace))
    }
    
    fileprivate func replaceItemCollectionItems(collectionId: ItemCollectionId, items: [ItemCollectionItem]) {
        self.itemCollectionItemTable.replaceItems(collectionId: collectionId, items: items)
        if self.currentItemCollectionItemsOperations[collectionId] == nil {
            self.currentItemCollectionItemsOperations[collectionId] = []
        }
        self.currentItemCollectionItemsOperations[collectionId]!.append(.replaceItems)
    }
    
    fileprivate func removeItemCollection(collectionId: ItemCollectionId) {
        var infos = self.itemCollectionInfoTable.getInfos(namespace: collectionId.namespace)
        if let index = infos.firstIndex(where: { $0.1 == collectionId }) {
            infos.remove(at: index)
            self.replaceItemCollectionInfos(namespace: collectionId.namespace, itemCollectionInfos: infos.map { ($0.1, $0.2) })
        }
        self.replaceItemCollectionItems(collectionId: collectionId, items: [])
    }
    
    fileprivate func filterStoredMessageIds(_ messageIds: Set<MessageId>) -> Set<MessageId> {
        var filteredIds = Set<MessageId>()
        
        for id in messageIds {
            if self.messageHistoryIndexTable.exists(id) {
                filteredIds.insert(id)
            } else {
                assert(true)
            }
        }
        
        return filteredIds
    }
    
    fileprivate func filterStoredMediaIds(namespace: MediaId.Namespace, ids: Set<Int64>) -> Set<Int64> {
        var filteredIds = Set<Int64>()
        
        for id in ids {
            if !self.mediaTable.exists(id: MediaId(namespace: namespace, id: id)) {
                filteredIds.insert(id)
            }
        }
        
        return filteredIds
    }
    
    fileprivate func storedMessageId(peerId: PeerId, namespace: MessageId.Namespace, timestamp: Int32) -> MessageId? {
        if let id = self.messageHistoryTable.findMessageId(peerId: peerId, namespace: namespace, timestamp: timestamp), id.namespace == namespace {
            return id
        } else {
            return nil
        }
    }
    
    fileprivate func putItemCacheEntry(id: ItemCacheEntryId, entry: CodableEntry) {
        self.itemCacheTable.put(id: id, entry: entry, metaTable: self.itemCacheMetaTable)
        self.currentUpdatedCacheEntryKeys.insert(id)
    }
    
    func retrieveItemCacheEntry(id: ItemCacheEntryId) -> CodableEntry? {
        return self.itemCacheTable.retrieve(id: id, metaTable: self.itemCacheMetaTable)
    }
    
    func clearItemCacheCollection(collectionId: ItemCacheCollectionId) {
        return self.itemCacheTable.removeAll(collectionId: collectionId)
    }
    
    fileprivate func removeItemCacheEntry(id: ItemCacheEntryId) {
        self.itemCacheTable.remove(id: id, metaTable: self.itemCacheMetaTable)
        self.currentUpdatedCacheEntryKeys.insert(id)
    }
    
    fileprivate func replaceGlobalMessageTagsHole(transaction: Transaction, globalTags: GlobalMessageTags, index: MessageIndex, with updatedIndex: MessageIndex?, messages: [StoreMessage]) {
        var allTagsMatch = true
        for tag in globalTags {
            self.globalMessageHistoryTagsTable.ensureInitialized(tag)
            
            if let entry = self.globalMessageHistoryTagsTable.get(tag, index: index), case .hole = entry {
                
            } else {
                allTagsMatch = false
            }
        }
        if allTagsMatch {
            for tag in globalTags {
                self.globalMessageHistoryTagsTable.remove(tag, index: index)
                self.currentGlobalTagsOperations.append(.remove([(tag, index)]))
                
                if let updatedIndex = updatedIndex {
                    self.globalMessageHistoryTagsTable.addHole(tag, index: updatedIndex)
                    self.currentGlobalTagsOperations.append(.insertHole(tag, updatedIndex))
                }
            }
            
            let _ = self.addMessages(transaction: transaction, messages: messages, location: .Random)
        }
    }
    
    fileprivate func setNoticeEntry(key: NoticeEntryKey, value: CodableEntry?) {
        let current = self.noticeTable.get(key: key)
        let updated: Bool
        if let current = current, let value = value {
            updated = current.data != value.data
        } else if (current != nil) != (value != nil) {
            updated = true
        } else {
            updated = false
        }
        if updated {
            self.noticeTable.set(key: key, value: value)
            self.currentUpdatedNoticeEntryKeys.insert(key)
        }
    }
    
    fileprivate func clearNoticeEntries() {
        self.noticeTable.clear()
    }
    
    fileprivate func setPendingMessageAction(type: PendingMessageActionType, id: MessageId, action: PendingMessageActionData?) {
        self.messageHistoryTable.setPendingMessageAction(id: id, type: type, action: action, pendingActionsOperations: &self.currentPendingMessageActionsOperations, updatedMessageActionsSummaries: &self.currentUpdatedMessageActionsSummaries)
    }
    
    fileprivate func getPendingMessageAction(type: PendingMessageActionType, id: MessageId) -> PendingMessageActionData? {
        return self.pendingMessageActionsTable.getAction(id: id, type: type)
    }
    
    fileprivate func replaceMessageTagSummary(peerId: PeerId, threadId: Int64?, tagMask: MessageTags, namespace: MessageId.Namespace, customTag: MemoryBuffer?, count: Int32, maxId: MessageId.Id) {
        let key = MessageHistoryTagsSummaryKey(tag: tagMask, peerId: peerId, threadId: threadId, namespace: namespace, customTag: customTag)
        self.messageHistoryTagsSummaryTable.replace(key: key, count: count, maxId: maxId, updatedSummaries: &self.currentUpdatedMessageTagSummaries)
    }

    /// The reset, then what the key learns from the answer's messages already stored (half the writers store first):
    /// each one's kinds, as an answer-learned membership. Those stored after it learn the same way through the hooks.
    fileprivate func resetMessageCounter(_ key: MessageCounterKey, holeUpperBound: MessageId.Id, count: Int32, confirmed: Bool, answerMessageIds: [MessageId.Id]) {
        self.messageCountersIndex.reset(key, holeUpperBound: holeUpperBound, count: count, confirmed: confirmed, answerMessageIds: answerMessageIds)
        for id in answerMessageIds {
            let messageId = MessageId(peerId: key.peerId, namespace: self.seedConfiguration.messageCounterNamespace, id: id)
            guard let index = self.messageHistoryIndexTable.getIndex(messageId), let message = self.messageHistoryTable.getMessage(index) else {
                continue
            }
            if let threadId = key.threadId, message.threadId != threadId {
                continue
            }
            let media = self.messageHistoryTable.renderMessageMedia(referencedMedia: message.referencedMedia, embeddedMediaData: message.embeddedMediaData)
            let kinds = self.seedConfiguration.messageCounterKinds(messageId, MessageHistoryTable.renderMessageAttributes(message), media)
            self.messageCountersIndex.setMembership(key, id: id, isMember: kinds.contains(key.kind))
        }
    }

    fileprivate func setUnstoredMessageCounterMembership(_ key: MessageCounterKey, id: MessageId.Id, isMember: Bool) {
        if self.messageHistoryIndexTable.exists(MessageId(peerId: key.peerId, namespace: self.seedConfiguration.messageCounterNamespace, id: id)) {
            assertionFailure("a stored message's counter membership changes through updateMessage")
            return
        }
        self.messageCountersIndex.setMembership(key, id: id, isMember: isMember)
    }
    
    fileprivate func searchMessages(peerId: PeerId?, query: String, tags: MessageTags?) -> [Message] {
        var result: [Message] = []
        for messageId in self.textIndexTable.search(peerId: peerId, text: query, tags: tags) {
            if let index = self.messageHistoryIndexTable.getIndex(messageId), let message = self.messageHistoryTable.getMessage(index) {
                result.append(self.messageHistoryTable.renderMessage(message, peerTable: self.peerTable, threadIndexTable: self.messageHistoryThreadIndexTable, storyTable: self.storyTable))
            } else {
                assertionFailure()
            }
        }
        return result
    }
    
    let canBeginTransactionsValue = Atomic<Bool>(value: true)
    public func setCanBeginTransactions(_ value: Bool, afterTransactionIfRunning: @escaping () -> Void) {
        self.queue.async {
            let previous = self.canBeginTransactionsValue.swap(value)
            if previous != value && value {
                let fs = self.queuedInternalTransactions.swap([])
                for f in fs {
                    f()
                }
            }
            afterTransactionIfRunning()
        }
    }
    
    private var queuedInternalTransactions = Atomic<[() -> Void]>(value: [])
    
    private func beginInternalTransaction(ignoreDisabled: Bool = false, _ f: @escaping () -> Void) {
        assert(self.queue.isCurrent())
        if ignoreDisabled || self.canBeginTransactionsValue.with({ $0 }) {
            f()
        } else {
            let _ = self.queuedInternalTransactions.modify { fs in
                var fs = fs
                fs.append(f)
                return fs
            }
        }
    }
    
    let isInTransaction: Atomic<Bool>

    /// Which rules decide an anchored chat's holes and anchor at an out-of-order or in-order store (`ProvedIndexRules.swift`).
    let indexRules: PostboxIndexRules
    /// Tests only: told of every decision the Lean index makes, with the view it read and the writes it asked for.
    let indexDecisionObserver: PostboxIndexDecisionObserver?
    /// Tests only: what the side-by-side check (`.checked`) does with a difference, and a change to the Lean decisions'
    /// writes it applies in memory (`ProvedIndexCheck.swift`).
    let indexCheckHooks: PostboxIndexCheckHooks
    /// Under `.checked`: how many checked rules are running (a rule nested in one runs Postbox's Swift alone), and the Lean
    /// decisions a check collects while its view is read (`decide` records them instead of applying them).
    var indexCheckDepth = 0
    var indexCheckCapture: [PostboxIndexDecision]?
    
    private func internalTransaction<T>(_ f: (Transaction) -> T, file: String = #file, line: Int = #line) -> (result: T, updatedTransactionStateVersion: Int64?, updatedMasterClientId: Int64?) {
        let _ = self.isInTransaction.swap(true)
        
        let startTime = CFAbsoluteTimeGetCurrent()
        
        self.valueBox.begin()
        let transaction = Transaction(queue: self.queue, postbox: self)
        self.afterBegin(transaction: transaction)
        let result = f(transaction)
        let (updatedTransactionState, updatedMasterClientId) = self.beforeCommit(currentTransaction: transaction)
        transaction.disposed = true
        self.valueBox.commit()
        let trimmed = self.memoryCacheTrim.run(tables: self.tables, timestamp: ProcessInfo.processInfo.systemUptime)
        if !trimmed.isEmpty {
            postboxLog("Postbox memory caches trimmed: \(trimmed.map { String(describing: type(of: $0)) })")
        }
        
        let endTime = CFAbsoluteTimeGetCurrent()
        let transactionDuration = endTime - startTime
        if transactionDuration > 0.01 {
            postboxLog("Postbox transaction took \(transactionDuration * 1000.0) ms, from: \(file):\(line)")
        }
        
        let _ = self.isInTransaction.swap(false)
        
        if let currentUpdatedState = self.currentUpdatedState {
            self.statePipe.putNext(currentUpdatedState)
        }
        self.currentUpdatedState = nil

        // Transaction.afterCommit: the transaction has committed.
        if !self.currentAfterCommitActions.isEmpty {
            let actions = self.currentAfterCommitActions
            self.currentAfterCommitActions = []
            for action in actions {
                action()
            }
        }
        
        return (result, updatedTransactionState, updatedMasterClientId)
    }
    
    public func transactionSignal<T, E>(userInteractive: Bool = false, _ f: @escaping(Subscriber<T, E>, Transaction) -> Disposable, file: String = #file, line: Int = #line) -> Signal<T, E> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            
            let f: () -> Void = {
                self.beginInternalTransaction {
                    let (_, updatedTransactionState, updatedMasterClientId) = self.internalTransaction({ transaction in
                        disposable.set(f(subscriber, transaction))
                    }, file: file, line: line)
                    
                    if updatedTransactionState != nil || updatedMasterClientId != nil {
                        //self.pipeNotifier.notify()
                    }
                    
                    if let updatedMasterClientId = updatedMasterClientId {
                        self.masterClientId.set(.single(updatedMasterClientId))
                    }
                }
            }
            if userInteractive {
                self.queue.justDispatchWithQoS(qos: DispatchQoS.userInteractive, f)
            } else {
                self.queue.justDispatch(f)
            }
            
            return disposable
        }
    }
    

    public func transaction<T>(userInteractive: Bool = false, ignoreDisabled: Bool = false, _ f: @escaping(Transaction) -> T, file: String = #file, line: Int = #line) -> Signal<T, NoError> {
        return Signal { subscriber in
            let f: () -> Void = {
                self.beginInternalTransaction(ignoreDisabled: ignoreDisabled, {
                    let (result, updatedTransactionState, updatedMasterClientId) = self.internalTransaction({ transaction in
                        return f(transaction)
                    }, file: file, line: line)
                    
                    if updatedTransactionState != nil || updatedMasterClientId != nil {
                        //self.pipeNotifier.notify()
                    }
                    
                    if let updatedMasterClientId = updatedMasterClientId {
                        self.masterClientId.set(.single(updatedMasterClientId))
                    }
                    
                    subscriber.putNext(result)
                    subscriber.putCompletion()
                })
            }
            if self.queue.isCurrent() && Queue.mainQueue().isCurrent() {
                f()
            } else if userInteractive {
                self.queue.justDispatchWithQoS(qos: DispatchQoS.userInteractive, f)
            } else {
                self.queue.justDispatch(f)
            }
            return EmptyDisposable
        }
    }
    
    func resolvedChatLocationInput(chatLocation: ChatLocationInput) -> Signal<(ResolvedChatLocationInput, Bool), NoError> {
        switch chatLocation {
        case let .peer(peerId, threadId):
            return .single((.peer(peerId: peerId, threadId: threadId), false))
        case .thread(_, _, let data):
            return Signal { subscriber in
                var isHoleFill = false
                return (data
                |> map { value -> (ResolvedChatLocationInput, Bool) in
                    let wasHoleFill = isHoleFill
                    isHoleFill = true
                    return (.external(value), wasHoleFill)
                }).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
            }
        case .customChatContents:
            assert(false)
            return .never()
        }
    }
    
    func peerIdsForLocation(_ chatLocation: ResolvedChatLocationInput, ignoreRelatedChats: Bool) -> MessageHistoryViewInput {
        var peerIds: MessageHistoryViewInput
        switch chatLocation {
            case let .peer(peerId, threadId):
                peerIds = .single(peerId: peerId, threadId: threadId)
                if !ignoreRelatedChats, threadId == nil, let associatedMessageId = self.cachedPeerDataTable.get(peerId)?.associatedHistoryMessageId, associatedMessageId.peerId != peerId {
                    peerIds = .associated(peerId, associatedMessageId)
                }
            case let .external(input):
                peerIds = .external(input)
        }
        return peerIds
    }
    
    public func aroundMessageOfInterestHistoryViewForChatLocation(_ chatLocation: ChatLocationInput, ignoreMessagesInTimestampRange: ClosedRange<Int32>?, ignoreMessageIds: Set<MessageId>, count: Int, trackHoles: Bool = true, clipHoles: Bool = true, topTaggedMessageIdNamespaces: Set<MessageId.Namespace>, tag: HistoryViewInputTag?, appendMessagesFromTheSameGroup: Bool, namespaces: MessageIdNamespaces, orderStatistics: MessageHistoryViewOrderStatistics, customUnreadMessageId: MessageId?, additionalData: [AdditionalMessageHistoryViewData], useRootInterfaceStateForThread: Bool) -> Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> {
        return self.resolvedChatLocationInput(chatLocation: chatLocation)
        |> mapToSignal { chatLocationData in
            let (chatLocation, isHoleFill) = chatLocationData
            
            let signal: Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> = self.transactionSignal(userInteractive: true, { subscriber, transaction in
                let peerIds = self.peerIdsForLocation(chatLocation, ignoreRelatedChats: false)
                
                var anchor: HistoryViewInputAnchor = .upperBound
                switch peerIds {
                case let .single(peerId, threadId):
                    if let customUnreadMessageId = customUnreadMessageId {
                        anchor = .message(customUnreadMessageId)
                    } else if threadId == nil, self.chatListTable.getPeerChatListIndex(peerId: peerId) != nil {
                        if let combinedState = self.readStateTable.getCombinedState(peerId), let state = combinedState.states.first, state.1.count != 0 {
                            switch state.1 {
                                case let .idBased(maxIncomingReadId, _, _, _, _):
                                    anchor = .message(MessageId(peerId: peerId, namespace: state.0, id: maxIncomingReadId))
                                case let .indexBased(maxIncomingReadIndex, _, _, _):
                                    anchor = .index(maxIncomingReadIndex)
                            }
                        } else if let scrollIndex = self.peerChatInterfaceStateTable.get(peerId)?.historyScrollMessageIndex {
                            anchor = .index(scrollIndex)
                        }
                    }
                case let .associated(mainId, associatedId):
                    var ids: [PeerId] = []
                    ids.append(mainId)
                    if let associatedId = associatedId {
                        ids.append(associatedId.peerId)
                    }
                    
                    var found = false
                    loop: for peerId in ids.reversed() {
                        if self.chatListTable.getPeerChatListIndex(peerId: mainId) != nil, let combinedState = self.readStateTable.getCombinedState(peerId), let state = combinedState.states.first, state.1.count != 0 {
                            found = true
                            switch state.1 {
                                case let .idBased(maxIncomingReadId, _, _, _, _):
                                    anchor = .message(MessageId(peerId: peerId, namespace: state.0, id: maxIncomingReadId))
                                case let .indexBased(maxIncomingReadIndex, _, _, _):
                                    anchor = .index(maxIncomingReadIndex)
                            }
                            break loop
                        }
                    }
                
                    if !found {
                        if let scrollIndex = self.peerChatInterfaceStateTable.get(mainId)?.historyScrollMessageIndex {
                            anchor = .index(scrollIndex)
                        }
                    }
                case let .external(input):
                    if let maxReadMessageId = input.maxReadIncomingMessageId {
                        anchor = .message(maxReadMessageId)
                    } else {
                        anchor = .upperBound
                    }
                }
                return self.syncAroundMessageHistoryViewForPeerId(subscriber: subscriber, peerIds: peerIds, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, count: count, trackHoles: trackHoles, clipHoles: clipHoles, anchor: anchor, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: topTaggedMessageIdNamespaces, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, namespaces: namespaces, orderStatistics: orderStatistics, additionalData: additionalData, useRootInterfaceStateForThread: useRootInterfaceStateForThread)
            })
                
            return signal
            |> map { (view, updateType, data) -> (MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?) in
                if isHoleFill {
                    return (view, .FillHole, data)
                } else {
                    return (view, updateType, data)
                }
            }
        }
    }
    
    public func aroundIdMessageHistoryViewForLocation(_ chatLocation: ChatLocationInput, ignoreMessagesInTimestampRange: ClosedRange<Int32>?, ignoreMessageIds: Set<MessageId>, count: Int, trackHoles: Bool = true, clipHoles: Bool = true, ignoreRelatedChats: Bool = false, messageId: MessageId, topTaggedMessageIdNamespaces: Set<MessageId.Namespace>, tag: HistoryViewInputTag?, appendMessagesFromTheSameGroup: Bool, namespaces: MessageIdNamespaces, orderStatistics: MessageHistoryViewOrderStatistics, additionalData: [AdditionalMessageHistoryViewData] = [], useRootInterfaceStateForThread: Bool = false, includeAnchorWhileLoading: Bool = false) -> Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> {
        return self.resolvedChatLocationInput(chatLocation: chatLocation)
        |> mapToSignal { chatLocationData in
            let (chatLocation, isHoleFill) = chatLocationData
            let signal: Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> = self.transactionSignal { subscriber, transaction in
                let peerIds = self.peerIdsForLocation(chatLocation, ignoreRelatedChats: ignoreRelatedChats)
                return self.syncAroundMessageHistoryViewForPeerId(subscriber: subscriber, peerIds: peerIds, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, count: count, trackHoles: trackHoles, clipHoles: clipHoles, anchor: .message(messageId), fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: topTaggedMessageIdNamespaces, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, namespaces: namespaces, orderStatistics: orderStatistics, additionalData: additionalData, useRootInterfaceStateForThread: useRootInterfaceStateForThread, includeAnchorWhileLoading: includeAnchorWhileLoading)
            }
                
            return signal
            |> map { (view, updateType, data) -> (MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?) in
                if isHoleFill {
                    return (view, .FillHole, data)
                } else {
                    return (view, updateType, data)
                }
            }
        }
    }
    
    public func aroundMessageHistoryViewForLocation(_ chatLocation: ChatLocationInput, ignoreMessagesInTimestampRange: ClosedRange<Int32>?, ignoreMessageIds: Set<MessageId>, anchor: HistoryViewInputAnchor, count: Int, trackHoles: Bool = true, clipHoles: Bool = true, ignoreRelatedChats: Bool = false, fixedCombinedReadStates: MessageHistoryViewReadState?, topTaggedMessageIdNamespaces: Set<MessageId.Namespace>, tag: HistoryViewInputTag?, appendMessagesFromTheSameGroup: Bool, namespaces: MessageIdNamespaces, orderStatistics: MessageHistoryViewOrderStatistics, additionalData: [AdditionalMessageHistoryViewData] = [], useRootInterfaceStateForThread: Bool = false, keepingMessageIdsUnderHoles: Set<MessageId> = Set()) -> Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> {
        return self.resolvedChatLocationInput(chatLocation: chatLocation)
        |> mapToSignal { chatLocationData -> Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> in
            let (chatLocation, isHoleFill) = chatLocationData
            let signal: Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> = self.transactionSignal { subscriber, transaction in
                let peerIds = self.peerIdsForLocation(chatLocation, ignoreRelatedChats: ignoreRelatedChats)
                
                return self.syncAroundMessageHistoryViewForPeerId(subscriber: subscriber, peerIds: peerIds, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, count: count, trackHoles: trackHoles, clipHoles: clipHoles, anchor: anchor, fixedCombinedReadStates: fixedCombinedReadStates, topTaggedMessageIdNamespaces: topTaggedMessageIdNamespaces, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, namespaces: namespaces, orderStatistics: orderStatistics, additionalData: additionalData, useRootInterfaceStateForThread: useRootInterfaceStateForThread, keepingMessageIdsUnderHoles: keepingMessageIdsUnderHoles)
            }
                
            return signal
            |> map { viewData -> (MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?) in
                let (view, updateType, data) = viewData
                if isHoleFill {
                    return (view, .FillHole, data)
                } else {
                    return (view, updateType, data)
                }
            }
        }
    }
    
    /// The peers a chat's cached data refers to, plus the chat's container peer. The
    /// history view's initial load and its replay must produce the same map, so both
    /// call this.
    func cachedPeerDataPeers(peerId: PeerId, cachedData: CachedPeerData?) -> [PeerId: Peer] {
        var peers: [PeerId: Peer] = [:]
        for id in cachedData?.peerIds ?? Set() {
            if let peer = self.peerTable.get(id) {
                peers[id] = peer
            }
        }
        if let peer = self.peerTable.get(peerId), let containerPeerId = peer.containerPeerId {
            if let containerPeer = self.peerTable.get(containerPeerId) {
                peers[containerPeerId] = containerPeer
            }
        }
        return peers
    }

    fileprivate func syncAroundMessageHistoryViewForPeerId(
        subscriber: Subscriber<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError>,
        peerIds: MessageHistoryViewInput,
        ignoreMessagesInTimestampRange: ClosedRange<Int32>?,
        ignoreMessageIds: Set<MessageId>,
        count: Int,
        trackHoles: Bool,
        clipHoles: Bool,
        anchor: HistoryViewInputAnchor,
        fixedCombinedReadStates: MessageHistoryViewReadState?,
        topTaggedMessageIdNamespaces: Set<MessageId.Namespace>,
        tag: HistoryViewInputTag?,
        appendMessagesFromTheSameGroup: Bool,
        namespaces: MessageIdNamespaces,
        orderStatistics: MessageHistoryViewOrderStatistics,
        additionalData: [AdditionalMessageHistoryViewData],
        useRootInterfaceStateForThread: Bool,
        includeAnchorWhileLoading: Bool = false,
        keepingMessageIdsUnderHoles: Set<MessageId> = Set()
    ) -> Disposable {
        var topTaggedMessages: [MessageId.Namespace: MessageHistoryTopTaggedMessage?] = [:]
        var mainPeerIdForTopTaggedMessages: (peerId: PeerId, threadId: Int64?)?
        if tag == nil {
            switch peerIds {
            case let .single(id, threadId):
                mainPeerIdForTopTaggedMessages = (id, threadId)
            case let .associated(id, _):
                mainPeerIdForTopTaggedMessages = (id, nil)
            case .external:
                mainPeerIdForTopTaggedMessages = nil
            }
        }
        if let peerId = mainPeerIdForTopTaggedMessages {
            for namespace in topTaggedMessageIdNamespaces {
                var messageId: MessageId?
                messageId = self.peerChatTopTaggedMessageIdsTable.get(peerId: peerId.peerId, threadId: peerId.threadId, namespace: namespace)
                if messageId == nil && peerId.threadId == nil {
                    messageId = self.peerChatTopTaggedMessageIdsTable.get(peerId: peerId.peerId, threadId: 0, namespace: namespace)
                }
                
                if let messageId {
                    if let index = self.messageHistoryIndexTable.getIndex(messageId) {
                        if let message = self.messageHistoryTable.getMessage(index) {
                            topTaggedMessages[namespace] = MessageHistoryTopTaggedMessage.intermediate(message)
                        } else {
                            assertionFailure()
                        }
                    } else {
                        //assertionFailure()
                    }
                } else {
                    let item: MessageHistoryTopTaggedMessage? = nil
                    topTaggedMessages[namespace] = item
                }
            }
        }
        
        var additionalDataEntries: [AdditionalMessageHistoryViewDataEntry] = []
        for data in additionalData {
            switch data {
                case let .cachedPeerData(peerId):
                    additionalDataEntries.append(.cachedPeerData(peerId, self.cachedPeerDataTable.get(peerId)))
                case let .cachedPeerDataMessages(peerId):
                    var messages: [MessageId: Message] = [:]
                    if let messageIds = self.cachedPeerDataTable.get(peerId)?.messageIds {
                        for id in messageIds {
                            if let message = self.getMessage(id) {
                                messages[id] = message
                            }
                        }
                    }
                    additionalDataEntries.append(.cachedPeerDataMessages(peerId, messages))
                case let .cachedPeerDataPeers(peerId):
                    additionalDataEntries.append(.cachedPeerDataPeers(peerId, self.cachedPeerDataPeers(peerId: peerId, cachedData: self.cachedPeerDataTable.get(peerId))))
                case let .message(id):
                    let messages = self.getMessageGroup(at: id)
                    additionalDataEntries.append(.message(id, messages ?? []))
                case let .peerChatState(peerId):
                    additionalDataEntries.append(.peerChatState(peerId, self.peerChatStateTable.get(peerId)?.getLegacy() as? PeerChatState))
                case .totalUnreadState:
                    additionalDataEntries.append(.totalUnreadState(self.messageHistoryMetadataTable.getTotalUnreadState(groupId: .root)))
                case let .peerNotificationSettings(peerId):
                    var notificationPeerId = peerId
                    if let peer = self.peerTable.get(peerId), let associatedPeerId = peer.associatedPeerId, peer.associatedPeerOverridesIdentity {
                        notificationPeerId = associatedPeerId
                    }
                    additionalDataEntries.append(.peerNotificationSettings(self.peerNotificationSettingsTable.getEffective(notificationPeerId)))
                case let .cacheEntry(entryId):
                    additionalDataEntries.append(.cacheEntry(entryId, self.retrieveItemCacheEntry(id: entryId)))
                case let .preferencesEntry(key):
                    additionalDataEntries.append(.preferencesEntry(key, self.preferencesTable.get(key: key)))
                case let .peerIsContact(peerId):
                    let value: Bool
                    if let contactPeer = self.peerTable.get(peerId), contactPeer.associatedPeerOverridesIdentity, let associatedPeerId = contactPeer.associatedPeerId {
                        value = self.contactsTable.isContact(peerId: associatedPeerId)
                    } else {
                        value = self.contactsTable.isContact(peerId: peerId)
                    }
                    additionalDataEntries.append(.peerIsContact(peerId, value))
                case let .peer(peerId):
                    additionalDataEntries.append(.peer(peerId, self.peerTable.get(peerId)))
            }
        }
        
        var readStates: MessageHistoryViewReadState?
        var transientReadStates: MessageHistoryViewReadState?
        switch peerIds {
            case let .single(peerId, threadId):
                if let threadId {
                    if let threadData = self.messageHistoryThreadIndexTable.get(peerId: peerId, threadId: threadId) {
                        transientReadStates = .peer([peerId: CombinedPeerReadState(states: [(0, .idBased(maxIncomingReadId: 0, maxOutgoingReadId: threadData.summary.maxOutgoingReadId, maxKnownId: 0, count: 0, markedUnread: false))])])
                    }
                } else {
                    if let readState = self.readStateTable.getCombinedState(peerId) {
                        transientReadStates = .peer([peerId: readState])
                    }
                }
            case let .associated(peerId, _):
                if let readState = self.readStateTable.getCombinedState(peerId) {
                    transientReadStates = .peer([peerId: readState])
                }
            case .external:
                transientReadStates = nil
        }
        
        if let fixedCombinedReadStates = fixedCombinedReadStates {
            readStates = fixedCombinedReadStates
        } else {
            readStates = transientReadStates
        }
        
        let mutableView = MutableMessageHistoryView(postbox: self, orderStatistics: orderStatistics, clipHoles: clipHoles, trackHoles: trackHoles, peerIds: peerIds, ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange, ignoreMessageIds: ignoreMessageIds, anchor: anchor, combinedReadStates: readStates, transientReadStates: transientReadStates, tag: tag, appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup, namespaces: namespaces, count: count, topTaggedMessages: topTaggedMessages, additionalDatas: additionalDataEntries, includeAnchorWhileLoading: includeAnchorWhileLoading, keepingMessageIdsUnderHoles: keepingMessageIdsUnderHoles)
        
        let initialUpdateType: ViewUpdateType = .Initial
        
        let (index, signal) = self.viewTracker.addMessageHistoryView(mutableView)
        
        let initialData: InitialMessageHistoryData
        switch peerIds {
        case let .single(peerId, threadId):
            initialData = self.initialMessageHistoryData(peerId: peerId, threadId: useRootInterfaceStateForThread ? nil : threadId)
        case let .associated(peerId, _):
            initialData = self.initialMessageHistoryData(peerId: peerId, threadId: nil)
        case let .external(input):
            switch input.content {
            case let .thread(peerId, id, _):
                initialData = self.initialMessageHistoryData(peerId: peerId, threadId: id)
            case .messages:
                initialData = InitialMessageHistoryData(
                    peer: nil,
                    storedInterfaceState: nil,
                    associatedMessages: [:]
                )
            }
        }
        
        subscriber.putNext((MessageHistoryView(mutableView), initialUpdateType, initialData))
        let disposable = signal.start(next: { next in
            subscriber.putNext((next.0, next.1, nil))
        })
        
        final class MarkedActionDisposable: Disposable {
            let disposable: ActionDisposable
            
            init(_ f: @escaping () -> Void) {
                self.disposable = ActionDisposable(action: f)
            }
            
            func dispose() {
                self.disposable.dispose()
            }
        }
        
        return MarkedActionDisposable { [weak self] in
            disposable.dispose()
            if let strongSelf = self {
                strongSelf.queue.justDispatch {
                    strongSelf.viewTracker.removeMessageHistoryView(index: index)
                }
            }
        }
    }
    
    private func initialMessageHistoryData(peerId: PeerId, threadId: Int64?) -> InitialMessageHistoryData {
        if let threadId = threadId {
            let chatInterfaceState = self.peerChatThreadInterfaceStateTable.get(PeerChatThreadId(peerId: peerId, threadId: threadId))
            var associatedMessages: [MessageId: Message] = [:]
            if let chatInterfaceState = chatInterfaceState {
                for id in chatInterfaceState.associatedMessageIds {
                    if let message = self.getMessage(id) {
                        associatedMessages[message.id] = message
                    }
                }
            }
            return InitialMessageHistoryData(peer: self.peerTable.get(peerId), storedInterfaceState: chatInterfaceState, associatedMessages: associatedMessages)
        } else {
            let chatInterfaceState = self.peerChatInterfaceStateTable.get(peerId)
            var associatedMessages: [MessageId: Message] = [:]
            if let chatInterfaceState = chatInterfaceState {
                for id in chatInterfaceState.associatedMessageIds {
                    if let message = self.getMessage(id) {
                        associatedMessages[message.id] = message
                    }
                }
            }
            return InitialMessageHistoryData(peer: self.peerTable.get(peerId), storedInterfaceState: chatInterfaceState, associatedMessages: associatedMessages)
        }
    }
    
    public func messageIndexAtId(_ id: MessageId) -> Signal<MessageIndex?, NoError> {
        return self.transaction { transaction -> Signal<MessageIndex?, NoError> in
            if let index = self.messageHistoryIndexTable.getIndex(id) {
                return .single(index)
            } else {
                return .single(nil)
            }
        }
        |> switchToLatest
    }
    
    public func messageAtId(_ id: MessageId) -> Signal<Message?, NoError> {
        return self.transaction { transaction -> Signal<Message?, NoError> in
            if let index = self.messageHistoryIndexTable.getIndex(id) {
                if let message = self.messageHistoryTable.getMessage(index) {
                    return .single(self.renderIntermediateMessage(message))
                } else {
                    return .single(nil)
                }
            } else {
                return .single(nil)
            }
        }
        |> switchToLatest
    }
    
    public func messagesAtIds(_ ids: [MessageId]) -> Signal<[Message], NoError> {
        return self.transaction { transaction -> Signal<[Message], NoError> in
            var messages: [Message] = []
            for id in ids {
                if let index = self.messageHistoryIndexTable.getIndex(id) {
                    if let message = self.messageHistoryTable.getMessage(index) {
                        messages.append(self.renderIntermediateMessage(message))
                    }
                }
            }
            return .single(messages)
        }
        |> switchToLatest
    }
    
    public func tailChatListView(groupId: PeerGroupId, filterPredicate: ChatListFilterPredicate?, count: Int, summaryComponents: ChatListEntrySummaryComponents, extractCachedData: ((CachedPeerData) -> AnyHashable?)?, accountPeerId: PeerId?) -> Signal<(ChatListView, ViewUpdateType), NoError> {
        return self.aroundChatListView(groupId: groupId, filterPredicate: filterPredicate, index: ChatListIndex.absoluteUpperBound, count: count, summaryComponents: summaryComponents, userInteractive: true, extractCachedData: extractCachedData, accountPeerId: accountPeerId)
    }
    
    public func aroundChatListView(groupId: PeerGroupId, filterPredicate: ChatListFilterPredicate? = nil, index: ChatListIndex, count: Int, summaryComponents: ChatListEntrySummaryComponents, userInteractive: Bool = false, extractCachedData: ((CachedPeerData) -> AnyHashable?)?, accountPeerId: PeerId?) -> Signal<(ChatListView, ViewUpdateType), NoError> {
        return self.transactionSignal(userInteractive: userInteractive, { [self] subscriber, transaction in
            let mutableView = MutableChatListView(postbox: self, currentTransaction: transaction, groupId: groupId, filterPredicate: filterPredicate, aroundIndex: index, count: count, summaryComponents: summaryComponents, extractCachedData: extractCachedData, accountPeerId: accountPeerId)
            mutableView.render(postbox: self)
            
            let (index, signal) = self.viewTracker.addChatListView(mutableView)
            
            subscriber.putNext((ChatListView(mutableView), .Generic))
            let disposable = signal.start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable { [weak self] in
                disposable.dispose()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        strongSelf.viewTracker.removeChatListView(index)
                    }
                }
            }
        })
    }
    
    public func contactPeerIdsView() -> Signal<ContactPeerIdsView, NoError> {
        return self.transactionSignal { [self] subscriber, transaction in
            let view = MutableContactPeerIdsView(remoteTotalCount: self.metadataTable.getRemoteContactCount(), peerIds: self.contactsTable.get())
            let (index, signal) = self.viewTracker.addContactPeerIdsView(view)
            
            subscriber.putNext(ContactPeerIdsView(view))
            
            let disposable = signal.start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable { [weak self] in
                disposable.dispose()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        strongSelf.viewTracker.removeContactPeerIdsView(index)
                    }
                }
            }
        }
    }
    
    public func searchContacts(query: String) -> Signal<([Peer], [PeerId: PeerPresence]), NoError> {
        return self.transaction { transaction -> Signal<([Peer], [PeerId: PeerPresence]), NoError> in
            let (_, contactPeerIds) = self.peerNameIndexTable.matchingPeerIds(tokens: (regular: stringIndexTokens(query, transliteration: .none), transliterated: stringIndexTokens(query, transliteration: .transliterated)), categories: [.contacts], chatListIndexTable: self.chatListIndexTable, contactTable: self.contactsTable)
            
            var contactPeers: [Peer] = []
            var presences: [PeerId: PeerPresence] = [:]
            for peerId in contactPeerIds {
                if let peer = self.peerTable.get(peerId) {
                    contactPeers.append(peer)
                    if let presence = self.peerPresenceTable.get(peerId) {
                        presences[peerId] = presence
                    }
                }
            }
            
            contactPeers.sort(by: { $0.indexName.indexName(.lastNameFirst) < $1.indexName.indexName(.lastNameFirst) })
            return .single((contactPeers, presences))
        } |> switchToLatest
    }
    
    public func searchPeers(query: String, predicate: ChatListFilterPredicate?) -> Signal<[RenderedPeer], NoError> {
        return self.transaction { transaction -> Signal<[RenderedPeer], NoError> in
            return .single(transaction.searchPeers(query: query, predicate: predicate))
        } |> switchToLatest
    }
    
    fileprivate func searchPeers(transaction: Transaction, query: String, predicate: ChatListFilterPredicate?) -> [RenderedPeer] {
        var peerIds = Set<PeerId>()
        var chatPeers: [RenderedPeer] = []
        
        var (chatPeerIds, contactPeerIds) = self.peerNameIndexTable.matchingPeerIds(tokens: (regular: stringIndexTokens(query, transliteration: .none), transliterated: stringIndexTokens(query, transliteration: .transliterated)), categories: [.chats, .contacts], chatListIndexTable: self.chatListIndexTable, contactTable: self.contactsTable)
        
        var additionalChatPeerIds: [PeerId] = []
        for peerId in chatPeerIds {
            for associatedId in self.reverseAssociatedPeerTable.get(peerId: peerId) {
                let inclusionIndex = self.chatListIndexTable.get(peerId: associatedId)
                if inclusionIndex.includedIndex(peerId: associatedId) != nil {
                    additionalChatPeerIds.append(associatedId)
                }
            }
        }
        chatPeerIds.append(contentsOf: additionalChatPeerIds)
        
        if let predicate {
            let globalNotificationSettings = self.getGlobalNotificationSettings(transaction: transaction)
            
            let filterImpl: (PeerId) -> Bool = { peerId in
                guard let peer = self.peerTable.get(peerId) else {
                    return false
                }
                let inclusion = self.chatListIndexTable.get(peerId: peerId)
                let isUnread = self.readStateTable.getCombinedState(peerId)?.isUnread ?? false
                let notificationsPeerId = peer.notificationSettingsPeerId ?? peerId
                let isContact = self.contactsTable.isContact(peerId: notificationsPeerId)
                let isRemovedFromTotalUnreadCount = resolvedIsRemovedFromTotalUnreadCount(globalSettings: globalNotificationSettings, peer: peer, peerSettings: self.peerNotificationSettingsTable.getEffective(notificationsPeerId))
                let messageCounterResult = resolveChatListMessageCounterResult(postbox: self, peerId: peer.id, kind: predicate.messageCounterKind)
                if predicate.includes(peer: peer, groupId: inclusion.inclusion.groupId ?? .root, isRemovedFromTotalUnreadCount: isRemovedFromTotalUnreadCount, isUnread: isUnread, isContact: isContact, messageCounterResult: messageCounterResult) {
                    return true
                } else {
                    return false
                }
            }
            
            chatPeerIds = chatPeerIds.filter(filterImpl)
            contactPeerIds = contactPeerIds.filter(filterImpl)
        }
        
        for peerId in chatPeerIds {
            if let peer = self.peerTable.get(peerId) {
                var peers = SimpleDictionary<PeerId, Peer>()
                peers[peer.id] = peer
                if let associatedPeerId = peer.associatedPeerId {
                    if let associatedPeer = self.peerTable.get(associatedPeerId) {
                        peers[associatedPeer.id] = associatedPeer
                    }
                }
                chatPeers.append(RenderedPeer(peerId: peer.id, peers: peers, associatedMedia: renderAssociatedMediaForPeers(postbox: self, peers: peers)))
                peerIds.insert(peerId)
            }
        }
        
        var contactPeers: [RenderedPeer] = []
        for peerId in contactPeerIds {
            if !peerIds.contains(peerId) {
                if let peer = self.peerTable.get(peerId) {
                    var peers = SimpleDictionary<PeerId, Peer>()
                    peers[peer.id] = peer
                    contactPeers.append(RenderedPeer(peerId: peer.id, peers: peers, associatedMedia: renderAssociatedMediaForPeers(postbox: self, peers: peers)))
                }
            }
        }
        
        contactPeers.sort(by: { lhs, rhs in
            lhs.peers[lhs.peerId]!.indexName.indexName(.lastNameFirst) < rhs.peers[rhs.peerId]!.indexName.indexName(.lastNameFirst)
        })
        return chatPeers + contactPeers
    }
    
    public func peerView(id: PeerId) -> Signal<PeerView, NoError> {
        return self.transactionSignal { [self] subscriber, transaction in
            let view = MutablePeerView(postbox: self, peerId: id, components: .all)
            let (index, signal) = self.viewTracker.addPeerView(view)
            
            subscriber.putNext(PeerView(view))
            
            let disposable = signal.start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable { [weak self] in
                disposable.dispose()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        strongSelf.viewTracker.removePeerView(index)
                    }
                }
            }
        }
    }
    
    public func multiplePeersView(_ ids: [PeerId]) -> Signal<MultiplePeersView, NoError> {
        return self.transactionSignal { [self] subscriber, transaction in
            let view = MutableMultiplePeersView(peerIds: ids, getPeer: { self.peerTable.get($0) }, getPeerPresence: { self.peerPresenceTable.get($0) })
            let (index, signal) = self.viewTracker.addMultiplePeersView(view)
            
            subscriber.putNext(MultiplePeersView(view))
            
            let disposable = signal.start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable { [weak self] in
                disposable.dispose()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        strongSelf.viewTracker.removeMultiplePeersView(index)
                    }
                }
            }
        }
    }
    
    public func loadedPeerWithId(_ id: PeerId) -> Signal<Peer, NoError> {
        return self.transaction { transaction -> Signal<Peer, NoError> in
            if let peer = self.peerTable.get(id) {
                return .single(peer)
            } else {
                return .never()
            }
        } |> switchToLatest
    }
    
    public func unreadMessageCountsView(items: [UnreadMessageCountsItem]) -> Signal<UnreadMessageCountsView, NoError> {
        return self.transactionSignal { [self] subscriber, transaction in
            let view = MutableUnreadMessageCountsView(postbox: self, items: items)
            let (index, signal) = self.viewTracker.addUnreadMessageCountsView(view)
            
            subscriber.putNext(UnreadMessageCountsView(view))
            
            let disposable = signal.start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable { [weak self] in
                disposable.dispose()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        strongSelf.viewTracker.removeUnreadMessageCountsView(index)
                    }
                }
            }
        }
    }
    
    public func recentPeers() -> Signal<[Peer], NoError> {
        return self.transaction { transaction -> Signal<[Peer], NoError> in
            let peerIds = self.peerRatingTable.get()
            var peers: [Peer] = []
            for peerId in peerIds {
                if let peer: Peer = self.peerTable.get(peerId) {
                    peers.append(peer)
                }
            }
            return .single(peers)
        } |> switchToLatest
    }
    
    public func stateView() -> Signal<PostboxStateView, NoError> {
        return self.transactionSignal { [self] subscriber, transaction in
            let mutableView = MutablePostboxStateView(state: self.getState())
            
            subscriber.putNext(PostboxStateView(mutableView))
            
            let (index, signal) = self.viewTracker.addPostboxStateView(mutableView)
            
            let disposable = signal.start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable { [weak self] in
                disposable.dispose()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        strongSelf.viewTracker.removePostboxStateView(index)
                    }
                }
            }
        }
    }
    
    public func messageHistoryHolesView() -> Signal<MessageHistoryHolesView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.queue.async {
                disposable.set(self.viewTracker.messageHistoryHolesViewSignal().start(next: { view in
                    subscriber.putNext(view)
                }))
            }
            return disposable
        }
    }
    
    public func chatListHolesView() -> Signal<ChatListHolesView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.queue.async {
                disposable.set(self.viewTracker.chatListHolesViewSignal().start(next: { view in
                    subscriber.putNext(view)
                }))
            }
            return disposable
        }
    }
    
    public func forumTopicListHolesView() -> Signal<ForumTopicListHolesView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.queue.async {
                disposable.set(self.viewTracker.forumTopicListHolesViewSignal().start(next: { view in
                    subscriber.putNext(view)
                }))
            }
            return disposable
        }
    }
    
    public func unsentMessageIdsView() -> Signal<UnsentMessageIdsView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.queue.async {
                disposable.set(self.viewTracker.unsentMessageIdsViewSignal().start(next: { view in
                    postboxLog("unsentMessageIdsView contents: \(view.ids)")
                    subscriber.putNext(view)
                }))
            }
            return disposable
        }
    }
    
    public func synchronizePeerReadStatesView() -> Signal<SynchronizePeerReadStatesView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.queue.async {
                disposable.set(self.viewTracker.synchronizePeerReadStatesViewSignal().start(next: { view in
                    subscriber.putNext(view)
                }))
            }
            return disposable
        }
    }
    
    public func itemCollectionsView(orderedItemListCollectionIds: [Int32], namespaces: [ItemCollectionId.Namespace], aroundIndex: ItemCollectionViewEntryIndex?, count: Int) -> Signal<ItemCollectionsView, NoError> {
        return self.transactionSignal { [self] subscriber, transaction in
            let itemListViews = orderedItemListCollectionIds.map { collectionId -> MutableOrderedItemListView in
                return MutableOrderedItemListView(postbox: self, collectionId: collectionId)
            }
            
            let mutableView = MutableItemCollectionsView(postbox: self, orderedItemListsViews: itemListViews, namespaces: namespaces, aroundIndex: aroundIndex, count: count)
            
            subscriber.putNext(ItemCollectionsView(mutableView))
            
            let (index, signal) = self.viewTracker.addItemCollectionView(mutableView)
            
            let disposable = signal.start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable { [weak self] in
                disposable.dispose()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        strongSelf.viewTracker.removeItemCollectionView(index)
                    }
                }
            }
        }
    }
    
    public func mergedOperationLogView(tag: PeerOperationLogTag, filterByPeerId: PeerId?, limit: Int) -> Signal<PeerMergedOperationLogView, NoError> {
        return self.transactionSignal { [self] subscriber, transaction in
            let view = MutablePeerMergedOperationLogView(postbox: self, tag: tag, filterByPeerId: filterByPeerId, limit: limit)
            
            subscriber.putNext(PeerMergedOperationLogView(view))
            
            let (index, signal) = self.viewTracker.addPeerMergedOperationLogView(view)
            
            let disposable = signal.start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable { [weak self] in
                disposable.dispose()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        strongSelf.viewTracker.removePeerMergedOperationLogView(index)
                    }
                }
            }
        }
    }
    
    public func timestampBasedMessageAttributesView(tag: UInt16) -> Signal<TimestampBasedMessageAttributesView, NoError> {
        return self.transactionSignal { [self] subscriber, transaction in
            let view = MutableTimestampBasedMessageAttributesView(postbox: self, tag: tag)
            let (index, signal) = self.viewTracker.addTimestampBasedMessageAttributesView(view)
            
            subscriber.putNext(TimestampBasedMessageAttributesView(view))
            
            let disposable = signal.start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable { [weak self] in
                disposable.dispose()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        strongSelf.viewTracker.removeTimestampBasedMessageAttributesView(index)
                    }
                }
            }
        }
    }
    
    fileprivate func operationLogGetNextEntryLocalIndex(peerId: PeerId, tag: PeerOperationLogTag) -> Int32 {
        return self.peerOperationLogTable.getNextEntryLocalIndex(peerId: peerId, tag: tag)
    }
    
    fileprivate func operationLogAddEntry(peerId: PeerId, tag: PeerOperationLogTag, tagLocalIndex: StorePeerOperationLogEntryTagLocalIndex, tagMergedIndex: StorePeerOperationLogEntryTagMergedIndex, contents: PostboxCoding) {
        self.peerOperationLogTable.addEntry(peerId: peerId, tag: tag, tagLocalIndex: tagLocalIndex, tagMergedIndex: tagMergedIndex, contents: contents, operations: &self.currentPeerMergedOperationLogOperations)
    }
    
    fileprivate func operationLogRemoveEntry(peerId: PeerId, tag: PeerOperationLogTag, tagLocalIndex: Int32) -> Bool {
        return self.peerOperationLogTable.removeEntry(peerId: peerId, tag: tag, tagLocalIndex: tagLocalIndex, operations: &self.currentPeerMergedOperationLogOperations)
    }
    
    fileprivate func operationLogRemoveAllEntries(peerId: PeerId, tag: PeerOperationLogTag) {
        self.peerOperationLogTable.removeAllEntries(peerId: peerId, tag: tag, operations: &self.currentPeerMergedOperationLogOperations)
    }
    
    fileprivate func operationLogRemoveEntries(peerId: PeerId, tag: PeerOperationLogTag, withTagLocalIndicesEqualToOrLowerThan maxTagLocalIndex: Int32) {
        self.peerOperationLogTable.removeEntries(peerId: peerId, tag: tag, withTagLocalIndicesEqualToOrLowerThan: maxTagLocalIndex, operations: &self.currentPeerMergedOperationLogOperations)
    }
    
    fileprivate func operationLogUpdateEntry(peerId: PeerId, tag: PeerOperationLogTag, tagLocalIndex: Int32, _ f: (PeerOperationLogEntry?) -> PeerOperationLogEntryUpdate) {
        self.peerOperationLogTable.updateEntry(peerId: peerId, tag: tag, tagLocalIndex: tagLocalIndex, f: f, operations: &self.currentPeerMergedOperationLogOperations)
    }
    
    fileprivate func operationLogEnumerateEntries(peerId: PeerId, tag: PeerOperationLogTag, _ f: (PeerOperationLogEntry) -> Bool) {
        self.peerOperationLogTable.enumerateEntries(peerId: peerId, tag: tag, f)
    }
    
    public func messageView(_ messageId: MessageId) -> Signal<MessageView, NoError> {
        return self.transactionSignal { [self] subscriber, transaction in
            let view = MutableMessageView(messageId: messageId, message: transaction.getMessage(messageId))
            
            subscriber.putNext(MessageView(view))
            
            let (index, signal) = self.viewTracker.addMessageView(view)
            
            let disposable = signal.start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable { [weak self] in
                disposable.dispose()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        strongSelf.viewTracker.removeMessageView(index)
                    }
                }
            }
        }
    }
    
    public func preferencesView(keys: [ValueBoxKey]) -> Signal<PreferencesView, NoError> {
        return self.transactionSignal { [self] subscriber, transaction in
            let view = MutablePreferencesView(postbox: self, keys: Set(keys))
            let (index, signal) = self.viewTracker.addPreferencesView(view)
            
            subscriber.putNext(PreferencesView(view))
            
            let disposable = signal.start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable { [weak self] in
                disposable.dispose()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        strongSelf.viewTracker.removePreferencesView(index)
                    }
                }
            }
        }
    }
    
    public func combinedView(keys: [PostboxViewKey]) -> Signal<CombinedView, NoError> {
        return self.transactionSignal { [self] subscriber, transaction in
            var views: [PostboxViewKey: MutablePostboxView] = [:]
            for key in keys {
                views[key] = postboxViewForKey(postbox: self, key: key)
            }
            let view = CombinedMutableView(views: views)
            let (index, signal) = self.viewTracker.addCombinedView(view)
            
            subscriber.putNext(view.immutableView())
            
            let disposable = signal.start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable { [weak self] in
                disposable.dispose()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        strongSelf.viewTracker.removeCombinedView(index)
                    }
                }
            }
        }
    }
    
    fileprivate func enumeratePreferencesEntries(_ f: (PreferencesEntry) -> Bool) {
        self.preferencesTable.enumerateEntries(f)
    }
    
    fileprivate func getPreferencesEntry(key: ValueBoxKey) -> PreferencesEntry? {
        return self.preferencesTable.get(key: key)
    }
    
    fileprivate func setPreferencesEntry(key: ValueBoxKey, value: PreferencesEntry?) {
        self.preferencesTable.set(key: key, value: value, operations: &self.currentPreferencesOperations)
    }

    fileprivate func globalNotificationSettingsUpdated() {
        self.currentNeedsReindexUnreadCounters = true
    }
    
    fileprivate func replaceOrderedItemListItems(collectionId: Int32, items: [OrderedItemListEntry]) {
        self.orderedItemListTable.replaceItems(collectionId: collectionId, items: items, operations: &self.currentOrderedItemListOperations)
    }
    
    fileprivate func addOrMoveToFirstPositionOrderedItemListItem(collectionId: Int32, item: OrderedItemListEntry, removeTailIfCountExceeds: Int?) {
        self.orderedItemListTable.addItemOrMoveToFirstPosition(collectionId: collectionId, item: item, removeTailIfCountExceeds: removeTailIfCountExceeds, operations: &self.currentOrderedItemListOperations)
    }
    
    fileprivate func removeOrderedItemListItem(collectionId: Int32, itemId: MemoryBuffer) {
        self.orderedItemListTable.remove(collectionId: collectionId, itemId: itemId, operations: &self.currentOrderedItemListOperations)
    }
    
    fileprivate func getOrderedListItemIds(collectionId: Int32) -> [MemoryBuffer] {
        return self.orderedItemListTable.getItemIds(collectionId: collectionId)
    }
    
    fileprivate func getOrderedItemListItem(collectionId: Int32, itemId: MemoryBuffer) -> OrderedItemListEntry? {
        return self.orderedItemListTable.getItem(collectionId: collectionId, itemId: itemId)
    }
    
    fileprivate func updateOrderedItemListItem(collectionId: Int32, itemId: MemoryBuffer, item: CodableEntry) {
        self.orderedItemListTable.updateItem(collectionId: collectionId, itemId: itemId, item: item, operations: &self.currentOrderedItemListOperations)
    }
    
    public func installStoreMessageAction(peerId: PeerId, _ f: @escaping ([StoreMessage], Transaction) -> Void) -> Disposable {
        let disposable = MetaDisposable()
        self.queue.async {
            if self.installedMessageActionsByPeerId[peerId] == nil {
                self.installedMessageActionsByPeerId[peerId] = Bag()
            }
            let index = self.installedMessageActionsByPeerId[peerId]!.add(f)
            disposable.set(ActionDisposable {
                self.queue.async {
                    if let bag = self.installedMessageActionsByPeerId[peerId] {
                        bag.remove(index)
                    }
                }
            })
        }
        return disposable
    }
    
    public func installStoreOrUpdateMessageAction(peerId: PeerId, action: StoreOrUpdateMessageAction) -> Disposable {
        let disposable = MetaDisposable()
        self.queue.async {
            if self.installedStoreOrUpdateMessageActionsByPeerId[peerId] == nil {
                self.installedStoreOrUpdateMessageActionsByPeerId[peerId] = Bag()
            }
            let index = self.installedStoreOrUpdateMessageActionsByPeerId[peerId]!.add(action)
            disposable.set(ActionDisposable {
                self.queue.async {
                    if let bag = self.installedStoreOrUpdateMessageActionsByPeerId[peerId] {
                        bag.remove(index)
                    }
                }
            })
        }
        return disposable
    }
    
    public func addHiddenChatFilterAndChatIds(peerIds: [PeerId]) -> Disposable {
        let disposable = MetaDisposable()
        
        let queue = self.queue
        let _ = (self.transaction { transaction -> [PeerId: Int] in
            var peerIndices: [PeerId: Int] = [:]
            for peerId in peerIds {
                peerIndices[peerId] = transaction.addChatHidden(peerId: peerId)
            }
            return peerIndices
        }).start(next: { [self] peerIndices in
            disposable.set(ActionDisposable { [weak self] in
                queue.async {
                    guard let `self` = self else {
                        return
                    }
                    let _ = (self.transaction { transaction -> Void in
                        for peerId in peerIds {
                            if let index = peerIndices[peerId] {
                                transaction.removeChatHidden(peerId: peerId, index: index)
                            }
                        }
                    }).start()
                }
            })
        })
        
        return disposable
    }
    
    fileprivate func scanMessages(peerId: PeerId, namespace: MessageId.Namespace, tag: MessageTags, _ f: (Message) -> Bool) {
        var index = MessageIndex.lowerBound(peerId: peerId, namespace: namespace)
        while true {
            let indices = self.messageHistoryTagsTable.laterIndices(tag: tag, peerId: peerId, namespace: namespace, index: index, includeFrom: false, count: 10)
            for index in indices {
                if let message = self.messageHistoryTable.getMessage(index) {
                    if !f(self.renderIntermediateMessage(message)) {
                        break
                    }
                } else {
                    assertionFailure()
                    break
                }
            }
            if let last = indices.last {
                index = last
            } else {
                break
            }
        }
    }
    
    fileprivate func scanMessages(peerId: PeerId, threadId: Int64, namespace: MessageId.Namespace, tag: MessageTags, _ f: (Message) -> Bool) {
        var index = MessageIndex.lowerBound(peerId: peerId, namespace: namespace)
        while true {
            let indices = self.messageHistoryThreadTagsTable.laterIndices(tag: tag, threadId: threadId, peerId: peerId, namespace: namespace, index: index, includeFrom: false, count: 10)
            for index in indices {
                if let message = self.messageHistoryTable.getMessage(index) {
                    if !f(self.renderIntermediateMessage(message)) {
                        break
                    }
                } else {
                    assertionFailure()
                    break
                }
            }
            if let last = indices.last {
                index = last
            } else {
                break
            }
        }
    }

    fileprivate func scanTopMessages(peerId: PeerId, namespace: MessageId.Namespace, limit: Int, _ f: (Message) -> Bool) {
        let lowerBound = MessageIndex.lowerBound(peerId: peerId, namespace: namespace)
        var index = MessageIndex.upperBound(peerId: peerId, namespace: namespace)
        var remainingLimit = limit
        while remainingLimit > 0 {
            let messages = self.messageHistoryTable.fetch(peerId: peerId, namespace: namespace, tag: nil, customTag: nil, threadId: nil, from: index, includeFrom: false, to: lowerBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), limit: 10)
            remainingLimit -= 10
            for message in messages {
                if !f(self.renderIntermediateMessage(message)) {
                    break
                }
            }
            if let last = messages.last {
                index = last.index
            } else {
                break
            }
        }
    }
    
    fileprivate func scanMessageAttributes(peerId: PeerId, namespace: MessageId.Namespace, limit: Int, _ f: (MessageId, [MessageAttribute]) -> Bool) {
        var remainingLimit = limit
        var index = MessageIndex.upperBound(peerId: peerId, namespace: namespace)
        while remainingLimit > 0 {
            let messages = self.messageHistoryTable.fetch(peerId: peerId, namespace: namespace, tag: nil, customTag: nil, threadId: nil, from: index, includeFrom: false, to: MessageIndex.lowerBound(peerId: peerId, namespace: namespace), ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), limit: 32)
            for message in messages {
                let attributes = MessageHistoryTable.renderMessageAttributes(message)
                if !f(message.id, attributes) {
                    break
                }
            }
            remainingLimit -= messages.count
            if let last = messages.last {
                index = last.index
            } else {
                break
            }
        }
    }
    
    fileprivate func invalidateMessageHistoryTagsSummary(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, tagMask: MessageTags, customTag: MemoryBuffer?) {
        self.invalidatedMessageHistoryTagsSummaryTable.insert(InvalidatedMessageHistoryTagsSummaryKey(peerId: peerId, namespace: namespace, tagMask: tagMask, threadId: threadId, customTag: customTag), operations: &self.currentInvalidateMessageTagSummaries)
    }
    
    fileprivate func removeInvalidatedMessageHistoryTagsSummaryEntry(_ entry: InvalidatedMessageHistoryTagsSummaryEntry) {
        self.invalidatedMessageHistoryTagsSummaryTable.remove(entry, operations: &self.currentInvalidateMessageTagSummaries)
    }
    
    fileprivate func removeInvalidatedMessageHistoryTagsSummaryEntriesWithCustomTags(peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, tagMask: MessageTags) {
        self.invalidatedMessageHistoryTagsSummaryTable.removeEntriesWithCustomTags(peerId: peerId, threadId: threadId, namespace: namespace, tagMask: tagMask, operations: &self.currentInvalidateMessageTagSummaries)
    }
    
    fileprivate func getRelativeUnreadChatListIndex(currentTransaction: Transaction, filtered: Bool, position: ChatListRelativePosition, groupId: PeerGroupId) -> ChatListIndex? {
        return self.chatListTable.getRelativeUnreadChatListIndex(postbox: self, currentTransaction: currentTransaction, filtered: filtered, position: position, groupId: groupId)
    }
    
    func getMessage(_ id: MessageId) -> Message? {
        if let index = self.messageHistoryIndexTable.getIndex(id) {
            if let message = self.messageHistoryTable.getMessage(index) {
                return self.renderIntermediateMessage(message)
            }
        }
        return nil
    }
    
    func getMessageGroup(at id: MessageId) -> [Message]? {
        guard let index = self.messageHistoryIndexTable.getIndex(id) else {
            return nil
        }
        if let messages = self.messageHistoryTable.getMessageGroup(at: index, limit: 16) {
            return messages.map(self.renderIntermediateMessage)
        } else {
            return nil
        }
    }
    
    fileprivate func getMessageForwardedGroup(_ id: MessageId) -> [Message]? {
        guard let index = self.messageHistoryIndexTable.getIndex(id) else {
            return nil
        }
        if let messages = self.messageHistoryTable.getMessageForwardedGroup(at: index, limit: 200) {
            return messages.map(self.renderIntermediateMessage)
        } else {
            return nil
        }
    }
    
    fileprivate func getMessageFailedGroup(_ id: MessageId) -> [Message]? {
        guard let index = self.messageHistoryIndexTable.getIndex(id) else {
            return nil
        }
        if let messages = self.messageHistoryTable.getMessageFailedGroup(at: index, limit: 100) {
            return messages.sorted(by: { lhs, rhs in
                return lhs.index < rhs.index
            }).map(self.renderIntermediateMessage)
        } else {
            return nil
        }
    }
    
    fileprivate func clearDeviceContactImportInfoIdentifiers() {
        let identifiers = self.deviceContactImportInfoTable.getIdentifiers()
        for identifier in identifiers {
            self.deviceContactImportInfoTable.set(identifier, value: nil)
        }
    }
    
    /// Whether the seed anchors `peerId`'s history in `namespace`.
    func keepsMessageHistoryAnchor(peerId: PeerId, namespace: MessageId.Namespace) -> Bool {
        return self.seedConfiguration.messageHistoryAnchoredNamespaces[peerId.namespace]?.contains(namespace) ?? false
    }

    func messageHistoryAnchor(transaction: Transaction, peerId: PeerId, namespace: MessageId.Namespace) -> MessageHistoryAnchor? {
        guard self.keepsMessageHistoryAnchor(peerId: peerId, namespace: namespace) else {
            return nil
        }
        if let anchor = self.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace) {
            let read = self.seedConfiguration.storedMessageHistoryAnchor(transaction, peerId, namespace, anchor)
            if read != anchor {
                self.setMessageHistoryAnchor(peerId: peerId, namespace: namespace, anchor: read)
                return self.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace) ?? read
            }
            return read
        }
        let initial = self.seedConfiguration.initialMessageHistoryAnchor(transaction, peerId, namespace)
        self.setMessageHistoryAnchor(peerId: peerId, namespace: namespace, anchor: initial)
        return self.messageHistoryAnchorTable.get(peerId: peerId, namespace: namespace) ?? initial
    }

    /// Sets the chat's anchor, then raises it to its derived value at once (`raiseMessageHistoryAnchor`: just below the
    /// lowest main hole above it, at most the newest stored message), as the Lean history model does after every write:
    /// a writer that sets an anchor below stored messages with no main hole between (a chat-list page's pts jump below the
    /// stored top, a fill to the top below a newer stored message) must not leave Postbox deciding by the lower anchor until
    /// its next store (phase C2; `docs/state-sync.md`, "The derived anchor lags an anchor write"). A writer adds its holes
    /// before it writes the anchor, or the raise passes the ids its hole is to cover.
    func setMessageHistoryAnchor(peerId: PeerId, namespace: MessageId.Namespace, anchor: MessageHistoryAnchor) {
        guard self.keepsMessageHistoryAnchor(peerId: peerId, namespace: namespace) else {
            return
        }
        // Under `.lean` the Lean index writes an id and raises; an anchor of none (a reset's) has no decision: the table
        // is written, and the raise (the index's) has nothing to raise.
        if self.decidesByLeanIndex, case let .id(id) = anchor {
            self.writeAnchorThroughLeanIndex(peerId: peerId, namespace: namespace, anchor: id)
            return
        }
        // Under `.checked` an id's write is checked with its raise, the Lean index's write; none's raise alone.
        var check: PostboxIndexCheck?
        if case let .id(id) = anchor {
            check = self.beginIndexCheck(peerId: peerId, namespace: namespace) {
                self.writeAnchorThroughLeanIndex(peerId: peerId, namespace: namespace, anchor: id)
            }
        }
        self.messageHistoryAnchorTable.set(peerId: peerId, namespace: namespace, anchor: anchor)
        self.raiseMessageHistoryAnchor(peerId: peerId, namespace: namespace)
        self.endIndexCheck(check)
    }

    func getGlobalNotificationSettings(transaction: Transaction) -> PostboxGlobalNotificationSettings {
        return self.seedConfiguration.getGlobalNotificationSettings(transaction) ?? self.seedConfiguration.defaultGlobalNotificationSettings
    }
    
    public func isMasterClient() -> Signal<Bool, NoError> {
        return self.transaction { transaction -> Signal<Bool, NoError> in
            let sessionClientId = self.sessionClientId
            return self.masterClientId.get()
                |> distinctUntilChanged
                |> map({ $0 == sessionClientId })
        } |> switchToLatest
    }
    
    public func becomeMasterClient() {
        let _ = self.transaction({ transaction in
            if self.metadataTable.masterClientId() != self.sessionClientId {
                self.currentUpdatedMasterClientId = self.sessionClientId
            }
        }).start()
    }
    
    public func clearCaches() {
        let _ = self.transaction({ _ in
            for table in self.tables {
                table.clearMemoryCache()
            }
        }).start()
    }

    func releaseMemory() {
        self.valueBox.releaseMemory()
    }
    
    public func optimizeStorage() -> Signal<Never, NoError> {
        return Signal { subscriber in
            self.valueBox.vacuum()
            subscriber.putCompletion()
            
            return EmptyDisposable
        }
    }
    
    fileprivate func addHolesEverywhere(peerNamespaces: [PeerId.Namespace], holeNamespace: MessageId.Namespace) {
        for peerId in self.chatListIndexTable.getAllPeerIds() {
            if peerNamespaces.contains(peerId.namespace) && self.messageHistoryMetadataTable.isInitialized(peerId) {
                self.addHole(peerId: peerId, threadId: nil, namespace: holeNamespace, space: .everywhere, range: 1 ... Int32.max - 1)
            }
        }
    }
    
    fileprivate func resetCustomTagHoles() {
        self.holeAdditions.record(peerId: nil, namespace: nil, range: 1 ... (Int32.max - 1))
        self.messageCustomTagHoleIndexTable.resetAll()
        self.messageCustomTagWithTagHoleIndexTable.resetAll()
    }

    fileprivate func clearTimestampBasedAttribute(id: MessageId, tag: UInt16) {
        self.timestampBasedMessageAttributesTable.remove(tag: tag, id: id, operations: &self.currentTimestampBasedMessageAttributesOperations)
    }
    
    fileprivate func removePeerTimeoutAttributeEntry(peerId: PeerId, timestamp: UInt32) {
        self.peerTimeoutPropertiesTable.remove(peerId: peerId, timestamp: timestamp)
    }
    
    fileprivate func setPeerThreadCombinedState(peerId: PeerId, state: StoredPeerThreadCombinedState?) {
        self.currentUpdatedPeerThreadCombinedStates.insert(peerId)
        self.peerThreadCombinedStateTable.set(peerId: peerId, state: state)
    }
    
    fileprivate func setPeerPinnedThreads(peerId: PeerId, threadIds: [Int64]) {
        self.currentUpdatedPinnedThreads.insert(peerId)
        self.messageHistoryThreadPinnedTable.set(peerId: peerId, threadIds: threadIds)
    }
    
    fileprivate func addChatHidden(peerId: PeerId) -> Int {
        let bag: Bag<Void>
        if let current = self.currentHiddenChatIds[peerId] {
            bag = current
        } else {
            bag = Bag()
            self.currentHiddenChatIds[peerId] = bag
        }
        self.currentUpdatedHiddenPeerIds = true
        return bag.add(Void())
    }
    
    fileprivate func removeChatHidden(peerId: PeerId, index: Int) {
        if let current = self.currentHiddenChatIds[peerId] {
            current.remove(index)
            self.currentUpdatedHiddenPeerIds = true
        }
    }
    
    fileprivate func reindexUnreadCounters(currentTransaction: Transaction) {
        let previousSummaries = self.groupMessageStatsTable.removeAll()
        let _ = CFAbsoluteTimeGetCurrent()
        let (totalStates, summaries) = self.chatListIndexTable.debugReindexUnreadCounts(postbox: self, currentTransaction: currentTransaction)
        
        let previousStates = self.messageHistoryMetadataTable.removeAllTotalUnreadStates()
        for (groupId, state) in totalStates {
            self.messageHistoryMetadataTable.setTotalUnreadState(groupId: groupId, state: state)
        }
        let emptyState = ChatListTotalUnreadState(absoluteCounters: [:], filteredCounters: [:])
        for groupId in Set(previousStates.keys).union(totalStates.keys) {
            let state = totalStates[groupId] ?? emptyState
            if (previousStates[groupId] ?? emptyState) != state {
                self.currentUpdatedTotalUnreadStates[groupId] = state
            }
        }
        
        for (groupId, summary) in summaries {
            self.groupMessageStatsTable.set(groupId: groupId, summary: summary)
        }
        let emptySummary = PeerGroupUnreadCountersCombinedSummary(namespaces: [:])
        for groupId in Set(previousSummaries.keys).union(summaries.keys) {
            let summary = summaries[groupId] ?? emptySummary
            if (previousSummaries[groupId] ?? emptySummary) != summary {
                self.currentUpdatedGroupTotalUnreadSummaries[groupId] = summary
            }
        }
    }
    
    public func failedMessageIdsView(peerId: PeerId) -> Signal<FailedMessageIdsView, NoError> {
        return self.transactionSignal { [self] subscriber, transaction in
            let view = MutableFailedMessageIdsView(peerId: peerId, ids: self.failedMessageIds(for: peerId))
            let (index, signal) = self.viewTracker.addFailedMessageIdsView(view)
            subscriber.putNext(view.immutableView())
            let disposable = signal.start(next: { next in
                subscriber.putNext(next)
            })
            
            return ActionDisposable { [weak self] in
                disposable.dispose()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        strongSelf.viewTracker.removeFailedMessageIdsView(index)
                    }
                }
            }
        }
    }
    
}

public class Postbox {
    public static let sharedQueue = Queue(name: "org.telegram.postbox.Postbox")
    
    let queue: Queue
    private let impl: QueueLocalObject<PostboxImpl>

    public let seedConfiguration: SeedConfiguration
    public let mediaBox: MediaBox
    /// Which rules decide an anchored chat's holes and anchor at an out-of-order or in-order store (`PostboxIndexRules`).
    public let indexRules: PostboxIndexRules
    
    private let isInTransaction = Atomic<Bool>(value: false)

    init(
        queue: Queue,
        basePath: String,
        seedConfiguration: SeedConfiguration,
        valueBox: SqliteValueBox,
        timestampForAbsoluteTimeBasedOperations: Int32,
        isMainProcess: Bool,
        isTemporary: Bool,
        tempDir: TempBoxDirectory?,
        useCaches: Bool,
        mediaEncryptionKey: MediaBoxEncryptionKey? = nil,
        indexRules: PostboxIndexRules = .swift,
        indexDecisionObserver: PostboxIndexDecisionObserver? = nil,
        indexCheckHooks: PostboxIndexCheckHooks = PostboxIndexCheckHooks()
    ) {
        self.queue = queue
        self.indexRules = indexRules

        self.seedConfiguration = seedConfiguration

        postboxLog("MediaBox path: \(basePath + "/media")")
        self.mediaBox = MediaBox(basePath: basePath + "/media", isMainProcess: isMainProcess)
        if let mediaEncryptionKey = mediaEncryptionKey {
            self.mediaBox.configureEncryption(key: mediaEncryptionKey)
        }

        let isInTransaction = self.isInTransaction
        
        self.impl = QueueLocalObject(queue: queue, generate: {
            let impl = PostboxImpl(
                queue: queue,
                basePath: basePath,
                seedConfiguration: seedConfiguration,
                valueBox: valueBox,
                timestampForAbsoluteTimeBasedOperations: timestampForAbsoluteTimeBasedOperations,
                isMainProcess: isMainProcess,
                isTemporary: isTemporary,
                tempDir: tempDir,
                useCaches: useCaches,
                isInTransaction: isInTransaction,
                indexRules: indexRules,
                indexDecisionObserver: indexDecisionObserver,
                indexCheckHooks: indexCheckHooks
            )
            return impl
        })
    }

    public func keychainEntryForKey(_ key: String) -> Data? {
        return self.impl.syncWith { impl -> Data? in
            return impl.keychainEntryForKey(key)
        }
    }

    public func setKeychainEntryForKey(_ key: String, value: Data) {
        self.impl.with { impl in
            impl.setKeychainEntryForKey(key, value: value)
        }
    }
    public func removeKeychainEntryForKey(_ key: String) {
        self.impl.with { impl in
            impl.removeKeychainEntryForKey(key)
        }
    }

    public func setCanBeginTransactions(_ value: Bool, afterTransactionIfRunning: @escaping () -> Void = {}) {
        let storageBox = self.mediaBox.storageBox
        self.impl.with { impl in
            impl.setCanBeginTransactions(value, afterTransactionIfRunning: {
                storageBox.setCanBeginTransactions(value, afterTransactionIfRunning: {
                    afterTransactionIfRunning()
                })
            })
        }
    }

    public func transactionSignal<T, E>(userInteractive: Bool = false, _ f: @escaping(Subscriber<T, E>, Transaction) -> Disposable) -> Signal<T, E> {
        return Signal<T, E> { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.transactionSignal(userInteractive: userInteractive, f).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func transaction<T>(userInteractive: Bool = false, ignoreDisabled: Bool = false, _ f: @escaping(Transaction) -> T, file: String = #file, line: Int = #line) -> Signal<T, NoError> {
        return Signal<T, NoError> { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.transaction(userInteractive: userInteractive, ignoreDisabled: ignoreDisabled, f, file: file, line: line).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func aroundMessageOfInterestHistoryViewForChatLocation(
        _ chatLocation: ChatLocationInput,
        ignoreMessagesInTimestampRange: ClosedRange<Int32>?,
        ignoreMessageIds: Set<MessageId>,
        count: Int,
        trackHoles: Bool = true,
        clipHoles: Bool = true,
        topTaggedMessageIdNamespaces: Set<MessageId.Namespace>,
        tag: HistoryViewInputTag?,
        appendMessagesFromTheSameGroup: Bool,
        namespaces: MessageIdNamespaces,
        orderStatistics: MessageHistoryViewOrderStatistics,
        customUnreadMessageId: MessageId?,
        additionalData: [AdditionalMessageHistoryViewData],
        useRootInterfaceStateForThread: Bool
    ) -> Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.aroundMessageOfInterestHistoryViewForChatLocation(
                    chatLocation,
                    ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange,
                    ignoreMessageIds: ignoreMessageIds,
                    count: count,
                    trackHoles: trackHoles,
                    clipHoles: clipHoles,
                    topTaggedMessageIdNamespaces: topTaggedMessageIdNamespaces,
                    tag: tag,
                    appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup,
                    namespaces: namespaces,
                    orderStatistics: orderStatistics,
                    customUnreadMessageId: customUnreadMessageId,
                    additionalData: additionalData,
                    useRootInterfaceStateForThread: useRootInterfaceStateForThread
                ).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable.strict()
        }
    }

    public func aroundIdMessageHistoryViewForLocation(
        _ chatLocation: ChatLocationInput,
        ignoreMessagesInTimestampRange: ClosedRange<Int32>?,
        ignoreMessageIds: Set<MessageId>,
        count: Int,
        trackHoles: Bool = true,
        clipHoles: Bool = true,
        ignoreRelatedChats: Bool = false,
        messageId: MessageId,
        topTaggedMessageIdNamespaces: Set<MessageId.Namespace>,
        tag: HistoryViewInputTag?,
        appendMessagesFromTheSameGroup: Bool,
        namespaces: MessageIdNamespaces,
        orderStatistics: MessageHistoryViewOrderStatistics,
        additionalData: [AdditionalMessageHistoryViewData] = [],
        useRootInterfaceStateForThread: Bool = false,
        includeAnchorWhileLoading: Bool = false
    ) -> Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.aroundIdMessageHistoryViewForLocation(
                    chatLocation,
                    ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange,
                    ignoreMessageIds: ignoreMessageIds,
                    count: count,
                    trackHoles: trackHoles,
                    clipHoles: clipHoles,
                    ignoreRelatedChats: ignoreRelatedChats,
                    messageId: messageId,
                    topTaggedMessageIdNamespaces: topTaggedMessageIdNamespaces,
                    tag: tag,
                    appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup,
                    namespaces: namespaces,
                    orderStatistics: orderStatistics,
                    additionalData: additionalData,
                    useRootInterfaceStateForThread: useRootInterfaceStateForThread,
                    includeAnchorWhileLoading: includeAnchorWhileLoading
                ).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable.strict()
        }
    }

    public func aroundMessageHistoryViewForLocation(
        _ chatLocation: ChatLocationInput,
        anchor: HistoryViewInputAnchor,
        ignoreMessagesInTimestampRange: ClosedRange<Int32>?,
        ignoreMessageIds: Set<MessageId>,
        count: Int,
        trackHoles: Bool = true,
        clipHoles: Bool = true,
        ignoreRelatedChats: Bool = false,
        fixedCombinedReadStates: MessageHistoryViewReadState?,
        topTaggedMessageIdNamespaces: Set<MessageId.Namespace>,
        tag: HistoryViewInputTag?,
        appendMessagesFromTheSameGroup: Bool,
        namespaces: MessageIdNamespaces,
        orderStatistics: MessageHistoryViewOrderStatistics,
        additionalData: [AdditionalMessageHistoryViewData] = [],
        useRootInterfaceStateForThread: Bool = false,
        keepingMessageIdsUnderHoles: Set<MessageId> = Set()
    ) -> Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.aroundMessageHistoryViewForLocation(
                    chatLocation,
                    ignoreMessagesInTimestampRange: ignoreMessagesInTimestampRange,
                    ignoreMessageIds: ignoreMessageIds,
                    anchor: anchor,
                    count: count,
                    trackHoles: trackHoles,
                    clipHoles: clipHoles,
                    ignoreRelatedChats: ignoreRelatedChats,
                    fixedCombinedReadStates: fixedCombinedReadStates,
                    topTaggedMessageIdNamespaces: topTaggedMessageIdNamespaces,
                    tag: tag,
                    appendMessagesFromTheSameGroup: appendMessagesFromTheSameGroup,
                    namespaces: namespaces,
                    orderStatistics: orderStatistics,
                    additionalData: additionalData,
                    useRootInterfaceStateForThread: useRootInterfaceStateForThread,
                    keepingMessageIdsUnderHoles: keepingMessageIdsUnderHoles
                ).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable.strict()
        }
    }

    public func messageIndexAtId(_ id: MessageId) -> Signal<MessageIndex?, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.messageIndexAtId(id).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func messageAtId(_ id: MessageId) -> Signal<Message?, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.messageAtId(id).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func messagesAtIds(_ ids: [MessageId]) -> Signal<[Message], NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.messagesAtIds(ids).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func tailChatListView(
        groupId: PeerGroupId,
        filterPredicate: ChatListFilterPredicate? = nil,
        count: Int,
        summaryComponents: ChatListEntrySummaryComponents,
        extractCachedData: ((CachedPeerData) -> AnyHashable?)? = nil,
        accountPeerId: PeerId? = nil
    ) -> Signal<(ChatListView, ViewUpdateType), NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.tailChatListView(
                    groupId: groupId,
                    filterPredicate: filterPredicate,
                    count: count,
                    summaryComponents: summaryComponents,
                    extractCachedData: extractCachedData,
                    accountPeerId: accountPeerId
                ).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func aroundChatListView(
        groupId: PeerGroupId,
        filterPredicate: ChatListFilterPredicate? = nil,
        index: ChatListIndex,
        count: Int,
        summaryComponents: ChatListEntrySummaryComponents,
        userInteractive: Bool = false,
        extractCachedData: ((CachedPeerData) -> AnyHashable?)? = nil,
        accountPeerId: PeerId? = nil
    ) -> Signal<(ChatListView, ViewUpdateType), NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.aroundChatListView(
                    groupId: groupId,
                    filterPredicate: filterPredicate,
                    index: index,
                    count: count,
                    summaryComponents: summaryComponents,
                    userInteractive: userInteractive,
                    extractCachedData: extractCachedData,
                    accountPeerId: accountPeerId
                ).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func contactPeerIdsView() -> Signal<ContactPeerIdsView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.contactPeerIdsView().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func searchContacts(query: String) -> Signal<([Peer], [PeerId: PeerPresence]), NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.searchContacts(query: query).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func searchPeers(query: String, predicate: ChatListFilterPredicate? = nil) -> Signal<[RenderedPeer], NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.searchPeers(query: query, predicate: predicate).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func peerView(id: PeerId) -> Signal<PeerView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.peerView(id: id).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func multiplePeersView(_ ids: [PeerId]) -> Signal<MultiplePeersView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.multiplePeersView(ids).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func loadedPeerWithId(_ id: PeerId) -> Signal<Peer, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.loadedPeerWithId(id).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func unreadMessageCountsView(items: [UnreadMessageCountsItem]) -> Signal<UnreadMessageCountsView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.unreadMessageCountsView(items: items).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func recentPeers() -> Signal<[Peer], NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.recentPeers().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func stateView() -> Signal<PostboxStateView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.stateView().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func messageHistoryHolesView() -> Signal<MessageHistoryHolesView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.messageHistoryHolesView().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func chatListHolesView() -> Signal<ChatListHolesView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.chatListHolesView().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }
    
    public func forumTopicListHolesView() -> Signal<ForumTopicListHolesView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.forumTopicListHolesView().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func unsentMessageIdsView() -> Signal<UnsentMessageIdsView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.unsentMessageIdsView().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func synchronizePeerReadStatesView() -> Signal<SynchronizePeerReadStatesView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.synchronizePeerReadStatesView().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func itemCollectionsView(
        orderedItemListCollectionIds: [Int32],
        namespaces: [ItemCollectionId.Namespace],
        aroundIndex: ItemCollectionViewEntryIndex?,
        count: Int
    ) -> Signal<ItemCollectionsView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.itemCollectionsView(
                    orderedItemListCollectionIds: orderedItemListCollectionIds,
                    namespaces: namespaces,
                    aroundIndex: aroundIndex,
                    count: count
                ).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func mergedOperationLogView(tag: PeerOperationLogTag, filterByPeerId: PeerId? = nil, limit: Int) -> Signal<PeerMergedOperationLogView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.mergedOperationLogView(tag: tag, filterByPeerId: filterByPeerId, limit: limit).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func timestampBasedMessageAttributesView(tag: UInt16) -> Signal<TimestampBasedMessageAttributesView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.timestampBasedMessageAttributesView(tag: tag).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func messageView(_ messageId: MessageId) -> Signal<MessageView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.messageView(messageId).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func preferencesView(keys: [ValueBoxKey]) -> Signal<PreferencesView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.preferencesView(keys: keys).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func combinedView(keys: [PostboxViewKey]) -> Signal<CombinedView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.combinedView(keys: keys).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func installStoreMessageAction(peerId: PeerId, _ f: @escaping ([StoreMessage], Transaction) -> Void) -> Disposable {
        let disposable = MetaDisposable()

        self.impl.with { impl in
            disposable.set(impl.installStoreMessageAction(peerId: peerId, f))
        }

        return disposable
    }
    
    public func installStoreOrUpdateMessageAction(peerId: PeerId, action: StoreOrUpdateMessageAction) -> Disposable {
        let disposable = MetaDisposable()

        self.impl.with { impl in
            disposable.set(impl.installStoreOrUpdateMessageAction(peerId: peerId, action: action))
        }

        return disposable
    }
    
    public func addHiddenChatIds(peerIds: [PeerId]) -> Disposable {
        let disposable = MetaDisposable()

        self.impl.with { impl in
            disposable.set(impl.addHiddenChatFilterAndChatIds(peerIds: peerIds))
        }

        return disposable
    }

    public func isMasterClient() -> Signal<Bool, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.isMasterClient().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func becomeMasterClient() {
        self.impl.with { impl in
            impl.becomeMasterClient()
        }
    }

    public func releaseMemory() {
        self.impl.with { impl in
            impl.releaseMemory()
        }
        self.mediaBox.storageBox.releaseMemory()
        self.mediaBox.cacheStorageBox.releaseMemory()
    }

    public func clearCaches() {
        self.impl.with { impl in
            impl.clearCaches()
        }
    }

    public func optimizeStorage() -> Signal<Never, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.optimizeStorage().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }

    public func failedMessageIdsView(peerId: PeerId) -> Signal<FailedMessageIdsView, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()

            self.impl.with { impl in
                disposable.set(impl.failedMessageIdsView(peerId: peerId).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion))
            }

            return disposable
        }
    }
}

/// The last hole additions, in memory, for the writers that must not close a range a hole was added over while they
/// waited (the Lean sync core's history commit). A nil peer or namespace is every one (the custom tags' reset).
struct PostboxHoleAdditions {
    private struct Addition {
        let sequence: Int64
        let peerId: PeerId?
        let namespace: MessageId.Namespace?
        let range: ClosedRange<MessageId.Id>
    }

    private static let limit = 1024

    private(set) var sequence: Int64 = 0
    private var additions: [Addition] = []
    /// Additions up to this sequence are forgotten.
    private var forgotten: Int64 = 0

    mutating func record(peerId: PeerId?, namespace: MessageId.Namespace?, range: ClosedRange<MessageId.Id>) {
        self.sequence += 1
        self.additions.append(Addition(sequence: self.sequence, peerId: peerId, namespace: namespace, range: range))
        if self.additions.count > PostboxHoleAdditions.limit {
            let dropped = self.additions.count - PostboxHoleAdditions.limit / 2
            self.forgotten = self.additions[dropped - 1].sequence
            self.additions.removeFirst(dropped)
        }
    }

    func added(peerId: PeerId, namespace: MessageId.Namespace, intersecting range: ClosedRange<MessageId.Id>, since sequence: Int64) -> Bool {
        if sequence < self.forgotten {
            return true
        }
        for addition in self.additions.reversed() {
            if addition.sequence <= sequence {
                break
            }
            if (addition.peerId == nil || addition.peerId == peerId) && (addition.namespace == nil || addition.namespace == namespace) && addition.range.overlaps(range) {
                return true
            }
        }
        return false
    }
}
