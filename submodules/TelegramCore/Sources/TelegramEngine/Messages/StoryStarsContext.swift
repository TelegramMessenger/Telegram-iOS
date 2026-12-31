import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// Stars that go to a story in one request. `privacy` is nil until the viewer chooses one (`storyStarsPrivacyToSend`).
struct StoryStarsBatch: Equatable {
    let randomId: Int64
    var count: Int32
    var privacy: TelegramPaidReactionPrivacy?
}

/// The Stars given to one story and not accepted by the server yet. Taps add up in `open`, which Undo takes back whole;
/// once committed a batch is sent, one at a time, and cannot be taken back.
struct StoryStarsQueue: Equatable {
    private(set) var open: StoryStarsBatch?
    /// The first is being sent.
    private(set) var committed: [StoryStarsBatch] = []

    /// Returns how many were added: fewer than `count` when the batch reaches the most one request can send.
    mutating func add(count: Int32, privacy: TelegramPaidReactionPrivacy?, maxCount: Int32, randomId: Int64) -> Int32 {
        var batch = self.open ?? StoryStarsBatch(randomId: randomId, count: 0, privacy: nil)
        let added = min(count, maxCount - batch.count)
        guard added > 0 else {
            return 0
        }
        batch.count += added
        batch.privacy = privacy ?? batch.privacy
        self.open = batch
        return added
    }

    /// Changes whose name Stars that are not sent yet go out in: those Undo can take back, and the batches that wait for
    /// the one being sent. An older name on one of these would come after the new choice and replace it.
    mutating func setPrivacy(_ privacy: TelegramPaidReactionPrivacy) {
        self.open?.privacy = privacy
        for index in self.committed.indices.dropFirst() {
            self.committed[index].privacy = privacy
        }
    }

    mutating func cancel() -> Bool {
        guard self.open != nil else {
            return false
        }
        self.open = nil
        return true
    }

    /// Returns the batch to send now: nil when there is nothing new, or another one is being sent.
    mutating func commit() -> StoryStarsBatch? {
        guard let batch = self.open else {
            return nil
        }
        self.open = nil
        self.committed.append(batch)
        return self.committed.count == 1 ? batch : nil
    }

    /// The batch being sent was accepted or refused; returns the next one to send.
    mutating func finish() -> StoryStarsBatch? {
        if !self.committed.isEmpty {
            self.committed.removeFirst()
        }
        return self.committed.first
    }
}

/// The stories a batch of Stars is on its way to. What the server says about such a story's Stars may or may not have the
/// batch in it, so the replay and the refreshes keep the stored counts until the answer comes, and the story is asked for
/// again afterwards.
final class StoryStarsInFlight {
    private let entries = Atomic<[StoryId: Bool]>(value: [:])

    func begin(_ id: StoryId) {
        let _ = self.entries.modify { entries in
            var entries = entries
            entries[id] = entries[id] ?? false
            return entries
        }
    }

    func contains(_ id: StoryId) -> Bool {
        return self.entries.with { $0[id] != nil }
    }

    func requireRefresh(_ id: StoryId) {
        let _ = self.entries.modify { entries in
            var entries = entries
            if entries[id] != nil {
                entries[id] = true
            }
            return entries
        }
    }

    /// `item` as the server sent it, with the Stars the stored copy has while a batch is on its way to the story.
    func keepingStoredStars(_ item: Stories.Item, storyId: StoryId, stored: Stories.Item?) -> Stories.Item {
        guard self.contains(storyId) else {
            return item
        }
        let kept = stored.map { _internal_storyKeepingStars(item, of: $0) } ?? item
        if stored == nil || kept != item {
            self.requireRefresh(storyId)
        }
        return kept
    }

    /// Returns true when something the server said was not used.
    func end(_ id: StoryId) -> Bool {
        var needsRefresh = false
        let _ = self.entries.modify { entries in
            var entries = entries
            needsRefresh = entries.removeValue(forKey: id) ?? false
            return entries
        }
        return needsRefresh
    }
}

/// Stars this account gave to a story that the story's counts do not have yet.
public struct PendingStoryStars: Equatable {
    /// Undo takes these back.
    public let undoable: Int
    /// Being sent, or waiting for their turn.
    public let sending: Int
    /// What the stored story says this account sent, without `sending`; nil until that is read, and for a story no store has.
    let storedCount: Int?

    public var total: Int {
        return self.undoable + self.sending
    }

    init(undoable: Int, sending: Int, storedCount: Int?) {
        self.undoable = undoable
        self.sending = sending
        self.storedCount = storedCount
    }

    /// How many Stars to show on top of a story that says this account sent `myCount`. The story and this value reach a
    /// screen separately, in either order, when a batch is accepted; neither order counts the batch twice or drops it.
    public func added(toStored myCount: Int) -> Int {
        guard let storedCount = self.storedCount else {
            return self.total
        }
        return max(0, storedCount + self.sending - myCount) + self.undoable
    }
}

extension TelegramPaidReactionPrivacy {
    /// nil when the server names this account by an input peer that says only "myself".
    init?(apiPrivacy: Api.PaidReactionPrivacy) {
        switch apiPrivacy {
        case .paidReactionPrivacyDefault:
            self = .default
        case .paidReactionPrivacyAnonymous:
            self = .anonymous
        case let .paidReactionPrivacyPeer(data):
            let namespace: PeerId.Namespace
            let id: Int64
            switch data.peer {
            case let .inputPeerChannel(channel):
                (namespace, id) = (Namespaces.Peer.CloudChannel, channel.channelId)
            case let .inputPeerChannelFromMessage(channel):
                (namespace, id) = (Namespaces.Peer.CloudChannel, channel.channelId)
            case let .inputPeerChat(chat):
                (namespace, id) = (Namespaces.Peer.CloudGroup, chat.chatId)
            case let .inputPeerUser(user):
                (namespace, id) = (Namespaces.Peer.CloudUser, user.userId)
            case let .inputPeerUserFromMessage(user):
                (namespace, id) = (Namespaces.Peer.CloudUser, user.userId)
            case .inputPeerEmpty, .inputPeerSelf:
                return nil
            }
            self = .peer(PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(id)))
        }
    }
}

/// Stars the server accepted: how many, and whose name they went out in.
struct StoryStarsSent: Equatable {
    let count: Int32
    let senderId: PeerId
    let isAnonymous: Bool
    /// The name the request gave to all of this account's Stars to the story; nil when it left the one they had.
    let name: TelegramPaidReactionPrivacy?

    init(count: Int32, privacy: TelegramPaidReactionPrivacy, isNamed: Bool, accountPeerId: PeerId) {
        self.count = count
        self.name = isNamed ? privacy : nil
        switch privacy {
        case .default:
            self.senderId = accountPeerId
            self.isAnonymous = false
        case .anonymous:
            self.senderId = accountPeerId
            self.isAnonymous = true
        case let .peer(peerId):
            self.senderId = peerId
            self.isAnonymous = false
        }
    }
}

private func adding(_ lhs: Int32, _ rhs: Int32) -> Int32 {
    let (sum, overflow) = max(0, lhs).addingReportingOverflow(rhs)
    return overflow ? Int32.max : sum
}

/// A story's reactions and top senders with `stars` counted, as `mergedMessageReactions` does it for a message.
private func countingStars(_ stars: StoryStarsSent, reactions: [MessageReaction], topReactors: [ReactionsMessageAttribute.TopPeer]) -> (reactions: [MessageReaction], topReactors: [ReactionsMessageAttribute.TopPeer]) {
    var reactions = reactions
    var topReactors = topReactors
    var total = stars.count
    if let index = reactions.firstIndex(where: { $0.value == .stars }) {
        total = adding(reactions[index].count, stars.count)
        reactions.remove(at: index)
    }
    reactions.insert(MessageReaction(value: .stars, count: total, chosenOrder: -1), at: 0)
    if let index = topReactors.firstIndex(where: { $0.isMy }) {
        topReactors[index].count = adding(topReactors[index].count, stars.count)
    } else {
        topReactors.append(ReactionsMessageAttribute.TopPeer(peerId: stars.senderId, count: stars.count, isTop: false, isMy: true, isAnonymous: stars.isAnonymous))
    }
    return (reactions, topReactors)
}

private func storyWithStars(_ item: Stories.Item, views: Stories.Item.Views?, myPaidReactionCount: Int32, myPaidReactionPrivacy: TelegramPaidReactionPrivacy?) -> Stories.Item {
    return Stories.Item(
        id: item.id,
        timestamp: item.timestamp,
        expirationTimestamp: item.expirationTimestamp,
        media: item.media,
        alternativeMediaList: item.alternativeMediaList,
        mediaAreas: item.mediaAreas,
        text: item.text,
        entities: item.entities,
        views: views,
        privacy: item.privacy,
        isPinned: item.isPinned,
        isExpired: item.isExpired,
        isPublic: item.isPublic,
        isCloseFriends: item.isCloseFriends,
        isContacts: item.isContacts,
        isSelectedContacts: item.isSelectedContacts,
        isForwardingDisabled: item.isForwardingDisabled,
        isEdited: item.isEdited,
        isMy: item.isMy,
        myReaction: item.myReaction,
        paid: item.paid,
        myPaidReactionCount: myPaidReactionCount,
        myPaidReactionPrivacy: myPaidReactionPrivacy,
        forwardInfo: item.forwardInfo,
        music: item.music,
        authorId: item.authorId,
        folderIds: item.folderIds
    )
}

private func engineStoryWithStars(_ item: EngineStoryItem, views: EngineStoryItem.Views?, myPaidReactionCount: Int32, myPaidReactionPrivacy: TelegramPaidReactionPrivacy?) -> EngineStoryItem {
    return EngineStoryItem(
        id: item.id,
        timestamp: item.timestamp,
        expirationTimestamp: item.expirationTimestamp,
        media: item.media,
        alternativeMediaList: item.alternativeMediaList,
        mediaAreas: item.mediaAreas,
        text: item.text,
        entities: item.entities,
        views: views,
        privacy: item.privacy,
        isPinned: item.isPinned,
        isExpired: item.isExpired,
        isPublic: item.isPublic,
        isPending: item.isPending,
        isCloseFriends: item.isCloseFriends,
        isContacts: item.isContacts,
        isSelectedContacts: item.isSelectedContacts,
        isForwardingDisabled: item.isForwardingDisabled,
        isEdited: item.isEdited,
        isMy: item.isMy,
        myReaction: item.myReaction,
        paid: item.paid,
        myPaidReactionCount: myPaidReactionCount,
        myPaidReactionPrivacy: myPaidReactionPrivacy,
        forwardInfo: item.forwardInfo,
        music: item.music,
        author: item.author,
        folderIds: item.folderIds
    )
}

/// The item with the Stars of `stored`: its total, its top senders, this account's count and the name it shows. For a story a batch is on its
/// way to, whose counts from the server may or may not have it.
func _internal_storyKeepingStars(_ item: Stories.Item, of stored: Stories.Item) -> Stories.Item {
    let itemStars = item.views?.reactions.first(where: { $0.value == .stars })
    let storedStars = stored.views?.reactions.first(where: { $0.value == .stars })
    let storedTopReactors = stored.views?.topReactors ?? []
    var updatedViews = item.views
    if itemStars != storedStars || (item.views?.topReactors ?? []) != storedTopReactors {
        var views = item.views ?? Stories.Item.Views(seenCount: 0, reactedCount: 0, forwardCount: 0, seenPeerIds: [], reactions: [], topReactors: [], paidUnlocksCount: 0, hasList: false)
        views.reactions.removeAll(where: { $0.value == .stars })
        if let storedStars {
            views.reactions.insert(storedStars, at: 0)
        }
        views.topReactors = storedTopReactors
        updatedViews = views.isEmpty ? nil : views
    }
    return storyWithStars(item, views: updatedViews, myPaidReactionCount: stored.myPaidReactionCount, myPaidReactionPrivacy: stored.myPaidReactionPrivacy)
}

/// Counts accepted Stars in every stored copy of the story. Everybody sees a channel's story's Stars; for a user's story
/// only this account's own count is known.
///
/// `storedBefore` is that count when the batch was sent. A list may have stored the server's story since, with the batch or
/// without it: a copy that has it is left alone, and `changedMeanwhile` tells that the story should be asked for again.
/// Returns the own count stored now, nil when no store has the story.
private func applyStoryStars(transaction: Transaction, id: StoryId, stars: StoryStarsSent, storedBefore: Int32?) -> (storedCount: Int32?, changedMeanwhile: Bool) {
    var changedMeanwhile = false
    _internal_transformStoredStory(transaction: transaction, peerId: id.peerId, id: id.id) { item in
        if item.myPaidReactionCount != storedBefore {
            changedMeanwhile = true
        }
        guard let storedBefore, item.myPaidReactionCount < adding(storedBefore, stars.count) else {
            return nil
        }
        var views = item.views
        if id.peerId.namespace == Namespaces.Peer.CloudChannel {
            var updatedViews = item.views ?? Stories.Item.Views(seenCount: 0, reactedCount: 0, forwardCount: 0, seenPeerIds: [], reactions: [], topReactors: [], paidUnlocksCount: 0, hasList: false)
            let counted = countingStars(stars, reactions: updatedViews.reactions, topReactors: updatedViews.topReactors)
            updatedViews.reactions = counted.reactions
            updatedViews.topReactors = counted.topReactors
            views = updatedViews
        }
        return storyWithStars(item, views: views, myPaidReactionCount: adding(item.myPaidReactionCount, stars.count), myPaidReactionPrivacy: stars.name ?? item.myPaidReactionPrivacy)
    }
    return (_internal_existingStoryItem(transaction: transaction, peerId: id.peerId, id: id.id)?.myPaidReactionCount, changedMeanwhile)
}

/// The same for an item a list holds, nil when the item has these Stars already: `storedCount` is what the stored story says
/// since they were counted, and a list may have loaded the story after that.
func _internal_engineStoryWithStars(_ item: EngineStoryItem, isChannel: Bool, stars: StoryStarsSent, storedCount: Int32?) -> EngineStoryItem? {
    if let storedCount, item.myPaidReactionCount >= storedCount {
        return nil
    }
    var views = item.views
    if isChannel {
        let counted = countingStars(stars, reactions: item.views?.reactions ?? [], topReactors: item.views?.topReactors ?? [])
        views = EngineStoryItem.Views(seenCount: item.views?.seenCount ?? 0, reactedCount: item.views?.reactedCount ?? 0, forwardCount: item.views?.forwardCount ?? 0, seenPeers: item.views?.seenPeers ?? [], reactions: counted.reactions, topReactors: counted.topReactors, paidUnlocksCount: item.views?.paidUnlocksCount ?? 0, hasList: item.views?.hasList ?? false)
    }
    return engineStoryWithStars(item, views: views, myPaidReactionCount: adding(item.myPaidReactionCount, stars.count), myPaidReactionPrivacy: stars.name ?? item.myPaidReactionPrivacy)
}

/// The same item under another name, nil when nothing changes: it has no Stars of this account, or that name already.
func _internal_engineStoryWithStarsPrivacy(_ item: EngineStoryItem, privacy: TelegramPaidReactionPrivacy) -> EngineStoryItem? {
    guard item.myPaidReactionCount > 0, item.myPaidReactionPrivacy != privacy else {
        return nil
    }
    return engineStoryWithStars(item, views: item.views, myPaidReactionCount: item.myPaidReactionCount, myPaidReactionPrivacy: privacy)
}

private func ownStarsPrivacy(_ item: Stories.Item?, accountPeerId: PeerId) -> TelegramPaidReactionPrivacy? {
    guard let own = item?.views?.topReactors.first(where: { $0.isMy }) else {
        return nil
    }
    guard !own.isAnonymous, let peerId = own.peerId else {
        return .anonymous
    }
    return peerId == accountPeerId ? .default : .peer(peerId)
}

/// Whose name a batch goes out in, nil to leave it as it is on the server.
///
/// The server applies a name to everything this account gave to the story. So after earlier Stars a batch without a choice
/// names nobody: the account's default can be what the viewer chose for another story, and would show the author who sent Stars
/// that were anonymous; the name the stored story says they have can have changed on another device since. When no store has
/// the story, and so nothing is known of earlier Stars, only an anonymous default is sent.
private func storyStarsPrivacyToSend(chosen: TelegramPaidReactionPrivacy?, own: TelegramPaidReactionPrivacy?, earlierCount: Int32?, accountDefault: TelegramPaidReactionPrivacy) -> TelegramPaidReactionPrivacy? {
    if let privacy = chosen ?? own {
        return privacy
    }
    if let earlierCount {
        return earlierCount > 0 ? nil : accountDefault
    }
    return accountDefault == .anonymous ? accountDefault : nil
}

/// nil when the channel the Stars should come from is not known.
private func apiPrivacy(_ privacy: TelegramPaidReactionPrivacy, transaction: Transaction) -> Api.PaidReactionPrivacy? {
    switch privacy {
    case .default:
        return .paidReactionPrivacyDefault
    case .anonymous:
        return .paidReactionPrivacyAnonymous
    case let .peer(peerId):
        return transaction.getPeer(peerId).flatMap(apiInputPeer).flatMap { .paidReactionPrivacyPeer(.init(peer: $0)) }
    }
}

/// Sends Stars to stories. Taps gather for `commitDelay` after the last one, and until then Undo takes them back; nothing is
/// counted in a story before the server accepts it, and nothing outlives the app: Stars not sent when it dies are not spent.
///
/// Everything here runs on `queue`, the main queue in the app, so a tap, Undo and the delay's end cannot cross.
final class StoryStarsContext {
    private enum SendError {
        case refused
    }

    private struct Prepared {
        let peer: Api.InputPeer
        let privacy: Api.PaidReactionPrivacy?
        let stars: StoryStarsSent
        let storedCount: Int32?
    }

    private struct Accepted {
        let stars: StoryStarsSent
        let updates: Api.Updates
        let storedCount: Int32?
        let needsRefresh: Bool
    }

    private final class Entry {
        var queue = StoryStarsQueue()
        var storedCount: Int?
        var timer: SwiftSignalKit.Timer?
        let sendDisposable = MetaDisposable()
        let pending = ValuePromise<PendingStoryStars?>(nil, ignoreRepeated: true)

        deinit {
            self.timer?.invalidate()
            self.sendDisposable.dispose()
        }
    }

    private let queue: Queue
    private let accountPeerId: PeerId
    private let postbox: Postbox
    private let network: Network
    private let stateManager: AccountStateManager
    private let commitDelay: Double
    private let refresh: (StoryId) -> Void

    private var entries: [StoryId: Entry] = [:]
    private var maxCount: Int32 = 2500
    private let configurationDisposable = MetaDisposable()
    private let isIdle = ValuePromise<Bool>(true, ignoreRepeated: true)
    private let failuresPipe = ValuePipe<StoryId>()

    /// `refresh` asks the server for a story whose answers were not used while Stars were on their way to it.
    init(queue: Queue, accountPeerId: PeerId, postbox: Postbox, network: Network, stateManager: AccountStateManager, commitDelay: Double, refresh: @escaping (StoryId) -> Void) {
        self.queue = queue
        self.accountPeerId = accountPeerId
        self.postbox = postbox
        self.network = network
        self.stateManager = stateManager
        self.commitDelay = commitDelay
        self.refresh = refresh

        self.configurationDisposable.set((postbox.preferencesView(keys: [PreferencesKeys.appConfiguration])
        |> map { view -> Int32? in
            let configuration = view.values[PreferencesKeys.appConfiguration]?.get(AppConfiguration.self)
            return (configuration?.data?["stars_paid_reaction_amount_max"] as? Double).flatMap { Int32(exactly: $0) }
        }
        |> deliverOn(queue)).start(next: { [weak self] maxCount in
            if let self, let maxCount, maxCount > 0 {
                self.maxCount = maxCount
            }
        }))
    }

    deinit {
        self.configurationDisposable.dispose()
    }

    /// Returns how many were added; the rest is over the most one request can send.
    func add(_ id: StoryId, count: Int32, privacy: TelegramPaidReactionPrivacy?) -> Int32 {
        assert(self.queue.isCurrent())
        guard id.id > 0 else {
            return 0
        }
        let entry = self.entry(id)
        let randomId = (UInt64(UInt32(bitPattern: Int32(Date().timeIntervalSince1970))) << 32) | UInt64(UInt32.random(in: UInt32.min ... UInt32.max))
        let added = entry.queue.add(count: count, privacy: privacy, maxCount: self.maxCount, randomId: Int64(bitPattern: randomId))
        if entry.queue.open != nil {
            entry.timer?.invalidate()
            let timer = SwiftSignalKit.Timer(timeout: self.commitDelay, repeat: false, completion: { [weak self] in
                self?.commit(id)
            }, queue: self.queue)
            entry.timer = timer
            timer.start()
        }
        self.publish(entry)
        return added
    }

    func undo(_ id: StoryId) -> Bool {
        assert(self.queue.isCurrent())
        guard let entry = self.entries[id], entry.queue.cancel() else {
            return false
        }
        entry.timer?.invalidate()
        entry.timer = nil
        self.publish(entry)
        return true
    }

    /// Changes whose name this account's Stars to the story show, and makes that the default. The server is told only when
    /// it has Stars from this account: `hasSent` says so for those given before this object followed the story.
    func updatePrivacy(_ id: StoryId, _ privacy: TelegramPaidReactionPrivacy, hasSent: Bool) -> Signal<Never, NoError> {
        assert(self.queue.isCurrent())
        var hasSent = hasSent
        if let entry = self.entries[id] {
            entry.queue.setPrivacy(privacy)
            if !entry.queue.committed.isEmpty {
                // The batch on its way stores the name it was sent with, which this one replaces.
                self.stateManager.storyStarsInFlight.requireRefresh(id)
            }
            if !entry.queue.committed.isEmpty || (entry.storedCount ?? 0) > 0 {
                hasSent = true
            }
        }
        let accountPeerId = self.accountPeerId
        let network = self.network
        let stateManager = self.stateManager
        return self.postbox.transaction { transaction -> (Api.InputPeer, Api.PaidReactionPrivacy, Stories.Item.Views?)? in
            _internal_setStarsReactionDefaultPrivacy(privacy: privacy, transaction: transaction)
            guard hasSent else {
                return nil
            }
            var updatedViews: Stories.Item.Views?
            _internal_transformStoredStory(transaction: transaction, peerId: id.peerId, id: id.id) { item in
                var views = item.views
                if let index = views?.topReactors.firstIndex(where: { $0.isMy }), let count = views?.topReactors[index].count {
                    let sender = StoryStarsSent(count: count, privacy: privacy, isNamed: true, accountPeerId: accountPeerId)
                    views?.topReactors[index].peerId = sender.senderId
                    views?.topReactors[index].isAnonymous = sender.isAnonymous
                    updatedViews = views
                }
                return storyWithStars(item, views: views, myPaidReactionCount: item.myPaidReactionCount, myPaidReactionPrivacy: item.myPaidReactionCount > 0 ? privacy : item.myPaidReactionPrivacy)
            }
            guard let peer = transaction.getPeer(id.peerId).flatMap(apiInputPeer), let apiPrivacy = apiPrivacy(privacy, transaction: transaction) else {
                return nil
            }
            return (peer, apiPrivacy, updatedViews)
        }
        |> mapToSignal { prepared -> Signal<Never, NoError> in
            guard let (peer, apiPrivacy, updatedViews) = prepared else {
                return .complete()
            }
            var updates: [InternalStoryUpdate] = []
            if let updatedViews {
                updates.append(.updateViews(peerId: id.peerId, views: [id.id: updatedViews]))
            }
            updates.append(.updateMyPaidReactionPrivacy(peerId: id.peerId, id: id.id, privacy: privacy))
            stateManager.injectStoryUpdates(updates: updates)
            return network.request(Api.functions.stories.togglePaidReactionPrivacy(peer: peer, storyId: id.id, private: apiPrivacy))
            |> `catch` { _ -> Signal<Api.Bool, NoError> in
                return .single(.boolFalse)
            }
            |> ignoreValues
        }
    }

    func commit(_ id: StoryId) {
        assert(self.queue.isCurrent())
        guard let entry = self.entries[id] else {
            return
        }
        entry.timer?.invalidate()
        entry.timer = nil
        let batch = entry.queue.commit()
        self.publish(entry)
        if let batch {
            self.send(id, entry, batch, needsRefresh: false)
        }
    }

    /// Completes when nothing is being sent.
    func commitAll() -> Signal<Never, NoError> {
        assert(self.queue.isCurrent())
        for id in self.entries.keys {
            self.commit(id)
        }
        return self.isIdle.get()
        |> filter { $0 }
        |> take(1)
        |> ignoreValues
    }

    /// nil until Stars are given to the story; afterwards a value stays, with nothing in it once everything was accepted.
    func pending(_ id: StoryId) -> Signal<PendingStoryStars?, NoError> {
        return Signal { [weak self] subscriber in
            guard let self else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            return self.entry(id).pending.get().start(next: subscriber.putNext)
        }
        |> runOn(self.queue)
    }

    /// The stories whose Stars the server refused. They were not spent, and are not in `pending` any more.
    var failures: Signal<StoryId, NoError> {
        return self.failuresPipe.signal()
    }

    private func entry(_ id: StoryId) -> Entry {
        if let entry = self.entries[id] {
            return entry
        }
        let entry = Entry()
        self.entries[id] = entry
        return entry
    }

    private func publish(_ entry: Entry) {
        let sending = entry.queue.committed.reduce(0, { $0 + Int($1.count) })
        entry.pending.set(PendingStoryStars(undoable: Int(entry.queue.open?.count ?? 0), sending: sending, storedCount: entry.storedCount))
        self.isIdle.set(self.entries.values.allSatisfy { $0.queue.committed.isEmpty })
    }

    private func send(_ id: StoryId, _ entry: Entry, _ batch: StoryStarsBatch, needsRefresh: Bool) {
        let accountPeerId = self.accountPeerId
        let postbox = self.postbox
        let network = self.network
        let stateManager = self.stateManager

        stateManager.storyStarsInFlight.begin(id)
        if needsRefresh {
            stateManager.storyStarsInFlight.requireRefresh(id)
        }

        let prepared = postbox.transaction { transaction -> Prepared? in
            let item = _internal_existingStoryItem(transaction: transaction, peerId: id.peerId, id: id.id)
            if let privacy = batch.privacy {
                _internal_setStarsReactionDefaultPrivacy(privacy: privacy, transaction: transaction)
            }
            let accountDefault = _internal_getStarsReactionDefaultPrivacy(transaction: transaction)
            let privacy = storyStarsPrivacyToSend(chosen: batch.privacy, own: ownStarsPrivacy(item, accountPeerId: accountPeerId), earlierCount: item?.myPaidReactionCount, accountDefault: accountDefault)
            guard let peer = transaction.getPeer(id.peerId).flatMap(apiInputPeer) else {
                return nil
            }
            var sentPrivacy: Api.PaidReactionPrivacy?
            if let privacy {
                guard let value = apiPrivacy(privacy, transaction: transaction) else {
                    return nil
                }
                sentPrivacy = value
            }
            return Prepared(peer: peer, privacy: sentPrivacy, stars: StoryStarsSent(count: batch.count, privacy: privacy ?? item?.myPaidReactionPrivacy ?? accountDefault, isNamed: privacy != nil, accountPeerId: accountPeerId), storedCount: item?.myPaidReactionCount)
        }
        |> deliverOn(self.queue)
        |> beforeNext { [weak self, weak entry] prepared in
            if let self, let entry, let storedCount = prepared?.storedCount {
                entry.storedCount = Int(storedCount)
                self.publish(entry)
            }
        }
        |> castError(SendError.self)

        let accepted = prepared
        |> mapToSignal { prepared -> Signal<(Prepared, Api.Updates), SendError> in
            guard let prepared else {
                return .fail(.refused)
            }
            // The same random_id every time: a batch whose answer was lost is not charged again.
            return requestRetryingTransientErrors(network.request(Api.functions.stories.sendPaidReaction(flags: prepared.privacy != nil ? (1 << 0) : 0, peer: prepared.peer, storyId: id.id, count: batch.count, randomId: batch.randomId, private: prepared.privacy)), logTag: "StoryStars", describe: {
                return "stories.sendPaidReaction \(id.peerId) \(id.id) count \(batch.count)"
            })
            |> mapError { _ -> SendError in
                return .refused
            }
            |> map { updates in
                return (prepared, updates)
            }
        }
        |> mapToSignal { prepared, updates -> Signal<Accepted, SendError> in
            return postbox.transaction { transaction -> Accepted in
                let (storedCount, changedMeanwhile) = applyStoryStars(transaction: transaction, id: id, stars: prepared.stars, storedBefore: prepared.storedCount)
                let needsRefresh = stateManager.storyStarsInFlight.end(id) || changedMeanwhile
                // Asked for before the server had these Stars.
                stateManager.storyViewRefreshContext.invalidate(peerId: id.peerId, ids: [id.id])
                stateManager.storyRefreshContext.invalidate(peerId: id.peerId, ids: [id.id])
                _internal_invalidateStoryResolution(postbox: postbox, peerId: id.peerId, ids: [id.id])
                return Accepted(stars: prepared.stars, updates: updates, storedCount: storedCount, needsRefresh: needsRefresh)
            }
            |> castError(SendError.self)
        }

        entry.sendDisposable.set((accepted
        |> deliverOn(self.queue)).start(next: { [weak self, weak entry] accepted in
            guard let self, let entry else {
                return
            }
            self.stateManager.injectStoryUpdates(updates: [.updateMyPaidReaction(peerId: id.peerId, id: id.id, stars: accepted.stars, storedCount: accepted.storedCount)])
            self.stateManager.addUpdates(accepted.updates)
            self.stateManager.starsContext?.add(balance: StarsAmount(value: -Int64(accepted.stars.count), nanos: 0), addTransaction: false)
            entry.storedCount = accepted.storedCount.flatMap { Int($0) }
            self.finished(id, entry, needsRefresh: accepted.needsRefresh)
        }, error: { [weak self, weak entry] _ in
            guard let self, let entry else {
                return
            }
            let needsRefresh = self.stateManager.storyStarsInFlight.end(id)
            self.finished(id, entry, needsRefresh: needsRefresh)
            self.failuresPipe.putNext(id)
        }))
    }

    private func finished(_ id: StoryId, _ entry: Entry, needsRefresh: Bool) {
        let next = entry.queue.finish()
        self.publish(entry)
        if let next {
            self.send(id, entry, next, needsRefresh: needsRefresh)
        } else if needsRefresh {
            self.refresh(id)
        }
    }
}
