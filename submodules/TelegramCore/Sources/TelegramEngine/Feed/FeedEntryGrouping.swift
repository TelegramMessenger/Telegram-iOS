import Foundation
import Postbox

/// A stored feed message, as the grouping helpers need it.
struct FeedPageMessage: Equatable {
    let id: MessageId
    let timestamp: Int32
    let groupingKey: Int64?
}

enum ForYouBatchElement: Equatable {
    case message(FeedPageMessage)
    /// One server item holding several messages (`feedItemMessageGroup`): one entry, whatever their grouping keys.
    case group([FeedPageMessage])
    case interests
}

private struct FeedAlbumKey: Hashable {
    let peerId: PeerId
    let groupingKey: Int64
}

private func makeFeedEntry(messages: [FeedPageMessage], groupingKey: Int64?, recommendations: [MessageId: EngineFeedRecommendation]) -> EngineFeedEntry {
    var newest = messages[0]
    for message in messages.dropFirst() {
        if message.timestamp > newest.timestamp || (message.timestamp == newest.timestamp && message.id.id > newest.id.id) {
            newest = message
        }
    }
    let attribution = messages.compactMap { recommendations[$0.id] }
    return EngineFeedEntry(
        position: EngineFeedPosition(date: newest.timestamp, peerId: newest.id.peerId, id: newest.id.id),
        messageIds: messages.map(\.id).sorted(),
        groupingKey: groupingKey,
        recommendations: attribution.isEmpty ? nil : attribution
    )
}

/// Builds items from one batch in the order given: an album's messages (same peer and grouping key) join
/// the entry of its first message, a server group is one entry and joins the entry of any of its messages or
/// albums already placed; repeated message ids are skipped.
func forYouItems(from batch: [ForYouBatchElement], recommendations: [MessageId: EngineFeedRecommendation] = [:]) -> [EngineForYouItem] {
    enum Slot {
        case interests
        case group(Int)
    }
    var slots: [Slot] = []
    var groups: [(groupingKey: Int64?, messages: [FeedPageMessage])] = []
    var albumIndex: [FeedAlbumKey: Int] = [:]
    var messageIndex: [MessageId: Int] = [:]
    func albumKey(_ message: FeedPageMessage) -> FeedAlbumKey? {
        return message.groupingKey.map { FeedAlbumKey(peerId: message.id.peerId, groupingKey: $0) }
    }
    for element in batch {
        let messages: [FeedPageMessage]
        switch element {
        case .interests:
            slots.append(.interests)
            continue
        case let .message(message):
            messages = [message]
        case let .group(groupMessages):
            messages = groupMessages
        }
        // The entry this element joins: the one holding one of its messages, else one of its albums.
        var index = messages.lazy.compactMap { messageIndex[$0.id] }.first
        if index == nil {
            index = messages.lazy.compactMap { albumKey($0).flatMap { albumIndex[$0] } }.first
        }
        let newMessages = messages.filter { messageIndex[$0.id] == nil }
        if newMessages.isEmpty {
            continue
        }
        let target: Int
        if let index {
            target = index
        } else {
            target = groups.count
            slots.append(.group(target))
            groups.append((messages.lazy.compactMap(\.groupingKey).first, []))
        }
        for message in newMessages {
            if messageIndex[message.id] == nil {
                messageIndex[message.id] = target
                groups[target].messages.append(message)
            }
            if let key = albumKey(message), albumIndex[key] == nil {
                albumIndex[key] = target
            }
        }
        if groups[target].groupingKey == nil {
            groups[target].groupingKey = newMessages.lazy.compactMap(\.groupingKey).first
        }
    }
    return slots.map { slot -> EngineForYouItem in
        switch slot {
        case .interests:
            return .interests
        case let .group(index):
            return .post(makeFeedEntry(messages: groups[index].messages, groupingKey: groups[index].groupingKey, recommendations: recommendations))
        }
    }
}

/// Groups one page of messages into entries, keeping the order of each entry's first message.
func groupFeedMessages(_ messages: [FeedPageMessage]) -> [EngineFeedEntry] {
    return forYouItems(from: messages.map(ForYouBatchElement.message)).compactMap { item -> EngineFeedEntry? in
        if case let .post(entry) = item {
            return entry
        } else {
            return nil
        }
    }
}

private func feedEntriesOverlap(_ lhs: EngineFeedEntry, _ rhs: EngineFeedEntry) -> Bool {
    if let groupingKey = lhs.groupingKey, groupingKey == rhs.groupingKey, lhs.peerId == rhs.peerId {
        return true
    }
    return !Set(lhs.messageIds).isDisjoint(with: rhs.messageIds)
}

private func unionFeedEntries(_ lhs: EngineFeedEntry, _ rhs: EngineFeedEntry) -> EngineFeedEntry {
    let existingIds = Set(lhs.recommendations?.map(\.messageId) ?? [])
    let recommendations = (lhs.recommendations ?? []) + (rhs.recommendations ?? []).filter { !existingIds.contains($0.messageId) }
    return EngineFeedEntry(
        position: max(lhs.position, rhs.position),
        messageIds: Array(Set(lhs.messageIds).union(rhs.messageIds)).sorted(),
        groupingKey: lhs.groupingKey ?? rhs.groupingKey,
        recommendations: recommendations.isEmpty ? nil : recommendations
    )
}

/// Merges a fetched page into the window. Entries that share a message id, or belong to one album (an
/// album can straddle two pages), become one entry. The result is newest first.
func mergeFeedEntries(_ existing: [EngineFeedEntry], _ page: [EngineFeedEntry]) -> [EngineFeedEntry] {
    var result = existing
    for entry in page {
        if let index = result.firstIndex(where: { feedEntriesOverlap($0, entry) }) {
            result[index] = unionFeedEntries(result[index], entry)
        } else {
            result.append(entry)
        }
    }
    return result.sorted(by: { $0.position > $1.position })
}

/// The read mark only moves forward: `candidate` when it is newer than `current`, otherwise nil.
func advancedFeedReadPosition(current: EngineFeedPosition?, candidate: EngineFeedPosition) -> EngineFeedPosition? {
    if let current, candidate <= current {
        return nil
    }
    return candidate
}

enum AddedFeedRevalidation: Equatable {
    case none
    /// The window is empty, so there is no top entry to page newer from: load the first page again.
    case reloadInitial
    case loadNewer
}

/// What `AddedFeedContext.revalidate()` does (the screen appears, the app comes to the foreground). Nothing while
/// the first page is loading; when newer posts are already known the pill offers them.
func addedFeedRevalidation(hasEntries: Bool, isLoadingInitial: Bool, hasNewer: Bool) -> AddedFeedRevalidation {
    if isLoadingInitial {
        return .none
    }
    if !hasEntries {
        return .reloadInitial
    }
    return hasNewer ? .none : .loadNewer
}

/// The batch's new items (`added`) and the feed's (`kept`); a refresh puts the first above the second, a load-more below.
private func mergingForYouBatch(into list: [EngineForYouItem], batch: [EngineForYouItem], atTop: Bool) -> (kept: [EngineForYouItem], added: [EngineForYouItem]) {
    var kept = list
    var knownIds = Set<MessageId>()
    var albumIndex: [FeedAlbumKey: Int] = [:]
    for (index, item) in kept.enumerated() {
        if case let .post(entry) = item {
            knownIds.formUnion(entry.messageIds)
            if let groupingKey = entry.groupingKey {
                albumIndex[FeedAlbumKey(peerId: entry.peerId, groupingKey: groupingKey)] = index
            }
        }
    }
    var added: [EngineForYouItem] = []
    var batchHasInterests = false
    for item in batch {
        switch item {
        case .interests:
            if !batchHasInterests {
                batchHasInterests = true
                added.append(.interests)
            }
        case let .post(entry):
            // A batch counts items, not albums, so an album can straddle two batches: its messages join the
            // entry already in the list. Two entries for one album would share one row identity, which the
            // list rejects.
            if let groupingKey = entry.groupingKey, let index = albumIndex[FeedAlbumKey(peerId: entry.peerId, groupingKey: groupingKey)], case let .post(existing) = kept[index] {
                kept[index] = .post(unionFeedEntries(existing, entry))
                knownIds.formUnion(entry.messageIds)
                continue
            }
            if knownIds.isDisjoint(with: entry.messageIds) {
                knownIds.formUnion(entry.messageIds)
                added.append(item)
            }
        }
    }
    if atTop && kept.contains(.interests) {
        // A refresh never moves the interests block: it stays where it was, below the posts it sat among, and the
        // batch's marker is dropped.
        added.removeAll(where: { $0 == .interests })
    } else if batchHasInterests {
        // Only the newest interests block stays.
        kept.removeAll(where: { $0 == .interests })
    }
    // A feed without a block takes the refresh batch's, but never between the new posts (they show as one run): it
    // moves to just after them. One above them splits nothing and stays; a load-more keeps the server's placement.
    if atTop, let marker = added.firstIndex(of: .interests), let firstPost = added.firstIndex(where: { $0 != .interests }), let lastPost = added.lastIndex(where: { $0 != .interests }), marker > firstPost, marker < lastPost {
        added.remove(at: marker)
        added.insert(.interests, at: lastPost)
    }
    return (kept, added)
}

/// Appends a `loadMore()` batch: known posts are skipped, and a block in the batch replaces the old one.
func appendingForYouBatch(_ list: [EngineForYouItem], _ batch: [EngineForYouItem]) -> [EngineForYouItem] {
    let merged = mergingForYouBatch(into: list, batch: batch, atTop: false)
    return merged.kept + merged.added
}

/// Puts new posts on top and uses the fresh response attribution for repeated posts.
func prependingForYouBatch(_ list: [EngineForYouItem], _ batch: [EngineForYouItem]) -> [EngineForYouItem] {
    return mergingForYouRefresh(list, batch).items
}

/// A pull to refresh replaces the feed with what it brought when that is at least this many new posts, a load-more's
/// batch (`forYouBatchLimit`): the old posts it did not bring are dropped from the list and from the stored feed. Fewer go
/// on top of the old posts, as every other refresh's do. Not tuned: refreshes seen on 2026-12-11 brought 31 items twice
/// (pulls a minute apart; 11 of the second's posts were new, the rest were already in the feed) and 101 once. A debug build launched with `TG_FOR_YOU_REPLACE_MIN_POSTS=<n>` replaces from n new
/// posts, so the replacement can be checked on screen without a refresh that brings 40.
let forYouReplacingRefreshMinimumPosts: Int = {
    #if DEBUG
    if let value = ProcessInfo.processInfo.environment["TG_FOR_YOU_REPLACE_MIN_POSTS"].flatMap({ Int($0) }), value > 0 {
        return value
    }
    #endif
    return 40
}()

/// What a refresh's batch makes of the feed (`ForYouFeedContext.refresh()`).
struct ForYouRefreshMerge: Equatable {
    /// The batch's new posts on top of the feed (`prependingForYouBatch`).
    var items: [EngineForYouItem]
    /// The batch's messages, which a pull's result keeps (`forYouItemsReplacedByRefresh`), when it brought at least
    /// `forYouReplacingRefreshMinimumPosts` new posts; nil otherwise.
    var keptIds: Set<MessageId>?

    /// The feed a pull's result leaves of `items` (`ForYouFeedContext.replaceWithLastRefresh(shownMessageIds:)`), nil without `keptIds`.
    var replacement: [EngineForYouItem]? {
        return self.keptIds.map { forYouItemsReplacedByRefresh(self.items, keptIds: $0) }
    }
}

/// The feed a pull's result replaces `items` with: only the posts with a message in `keptIds` (the refresh batch's,
/// new or already in the feed; a refresh puts the latter in their old places) and the interests block (a refresh never
/// drops it), in the order `items` has them. Nothing moves, so what shows them stays as it is; the rows between them go.
/// Taken from the feed as it is when replaced: an album a load-more completed meanwhile stays whole, and a load-more's
/// posts below the old ones go with them.
func forYouItemsReplacedByRefresh(_ items: [EngineForYouItem], keptIds: Set<MessageId>) -> [EngineForYouItem] {
    return items.filter { item in
        switch item {
        case .interests:
            return true
        case let .post(entry):
            return !keptIds.isDisjoint(with: entry.messageIds)
        }
    }
}

/// Whether replacing `items` (`forYouItemsReplacedByRefresh`) drops only posts below the screen: every post it drops
/// comes after the last post with a message in `shownMessageIds`, the posts drawn on screen. Then nothing on screen or
/// above it goes, so nothing there moves, whichever row the list keeps in place. A post it drops above the screen, even
/// one under the header, could be the row the list's pass anchors to, and the rows on screen would then jump by its
/// height. With no post on screen it cannot tell where the screen is, and it does not replace.
func forYouReplacementOnlyDropsBelowScreen(_ items: [EngineForYouItem], keptIds: Set<MessageId>, shownMessageIds: Set<MessageId>) -> Bool {
    let lastShown = items.lastIndex(where: { item in
        if case let .post(entry) = item {
            return !shownMessageIds.isDisjoint(with: entry.messageIds)
        }
        return false
    })
    guard let lastShown else {
        return false
    }
    for case let .post(entry) in items[...lastShown] where keptIds.isDisjoint(with: entry.messageIds) {
        return false
    }
    return true
}

/// What a dislike does to the feed (`ForYouFeedContext.dropUnseenTail`; the server team, 2026-12-16), by the posts of the
/// rows the list draws (`shownMessageIds`) and whether it draws the interests block (`interestsShown`): the posts the next
/// load-more brings must follow the dislike.
enum ForYouTailCut {
    /// No post is drawn: there is no telling where the screen is, and nothing changes.
    case screenUnknown
    /// The last item drawn is the feed's last: there is no tail, but a load-more in flight was asked before the dislike,
    /// and goes (the review of 2026-12-16).
    case nothingBelow
    /// The items up to the last one drawn. What follows goes, an interests block among it: it was not seen either. One
    /// the list draws stays (the review of 2026-12-16: it went from the screen at the feed's end).
    case keep([EngineForYouItem])
}

func forYouTailCut(_ items: [EngineForYouItem], shownMessageIds: Set<MessageId>, interestsShown: Bool) -> ForYouTailCut {
    let lastShownPost = items.lastIndex(where: { item in
        if case let .post(entry) = item {
            return !shownMessageIds.isDisjoint(with: entry.messageIds)
        }
        return false
    })
    guard var lastShown = lastShownPost else {
        return .screenUnknown
    }
    if interestsShown, let interests = items.lastIndex(where: { item in
        if case .interests = item {
            return true
        }
        return false
    }) {
        lastShown = max(lastShown, interests)
    }
    guard lastShown + 1 < items.count else {
        return .nothingBelow
    }
    return .keep(Array(items[...lastShown]))
}

/// What the feed does on a dislike's answer (`ForYouFeedContext.dropUnseenTail`). A load-more in flight was sent before
/// the dislike (the screen sends none while a dislike is out: `NewsPostVoteQueue.holdsLoadMore`), so it is cancelled; with
/// no other dislike to come (`restartsLoadMore`) it goes again in the same step, so the list's loading row never leaves
/// (the review of 2026-12-16).
struct ForYouDislikeOutcome {
    /// The feed after the cut; nil: the items stay.
    var items: [EngineForYouItem]?
    var cancelsLoadMore: Bool
    var restartsLoadMore: Bool

    /// The feed's state changes: the screen asks its bottom edge again once it lands.
    var changes: Bool {
        return self.items != nil || self.cancelsLoadMore
    }
}

func forYouDislikeOutcome(_ items: [EngineForYouItem], shownMessageIds: Set<MessageId>, interestsShown: Bool, isLoadingMore: Bool, restartsLoadMore: Bool) -> ForYouDislikeOutcome {
    switch forYouTailCut(items, shownMessageIds: shownMessageIds, interestsShown: interestsShown) {
    case .screenUnknown:
        return ForYouDislikeOutcome(items: nil, cancelsLoadMore: false, restartsLoadMore: false)
    case .nothingBelow:
        return ForYouDislikeOutcome(items: nil, cancelsLoadMore: isLoadingMore, restartsLoadMore: isLoadingMore && restartsLoadMore)
    case let .keep(kept):
        return ForYouDislikeOutcome(items: kept, cancelsLoadMore: isLoadingMore, restartsLoadMore: isLoadingMore && restartsLoadMore)
    }
}

/// The feed a replacing refresh's batch makes (`ForYouFeedContext.refreshReplacing(completion:)`, For you's New posts
/// pill and an open long after the last): the batch alone, as a first load would list it. nil when it has no post: the
/// feed stays as it was rather than empty.
func forYouReplacementItems(batch: [EngineForYouItem]) -> [EngineForYouItem]? {
    let items = appendingForYouBatch([], batch)
    guard forYouPostCount(items) > 0 else {
        return nil
    }
    return items
}

func mergingForYouRefresh(_ list: [EngineForYouItem], _ batch: [EngineForYouItem]) -> ForYouRefreshMerge {
    var incoming: [MessageId: EngineFeedRecommendation] = [:]
    for case let .post(entry) in batch {
        for recommendation in entry.recommendations ?? [] {
            incoming[recommendation.messageId] = recommendation
        }
    }
    let merged = mergingForYouBatch(into: list, batch: batch, atTop: true)
    var items = merged.added + merged.kept
    if !incoming.isEmpty {
        items = items.map { item in
            guard case let .post(entry) = item, entry.messageIds.contains(where: { incoming[$0] != nil }) else { return item }
            let previous = Dictionary(uniqueKeysWithValues: (entry.recommendations ?? []).map { ($0.messageId, $0) })
            let recommendations = entry.messageIds.compactMap { incoming[$0] ?? previous[$0] }
            return .post(EngineFeedEntry(position: entry.position, messageIds: entry.messageIds, groupingKey: entry.groupingKey, recommendations: recommendations))
        }
    }
    var keptIds: Set<MessageId>?
    if forYouPostCount(merged.added) >= forYouReplacingRefreshMinimumPosts {
        var ids = Set<MessageId>()
        for case let .post(entry) in batch {
            ids.formUnion(entry.messageIds)
        }
        keptIds = ids
    }
    return ForYouRefreshMerge(items: items, keptIds: keptIds)
}

func forYouPostCount(_ items: [EngineForYouItem]) -> Int {
    var count = 0
    for item in items {
        if case .post = item {
            count += 1
        }
    }
    return count
}

/// The `feed.getForYou` limit for the next batch: a feed without posts opens with a larger one.
func forYouBatchLimit(for items: [EngineForYouItem]) -> Int32 {
    return forYouPostCount(items) == 0 ? 100 : 40
}

/// The `feed.getForYou` limit for a `refresh()` (a pull to refresh, the refresh on opening News, Reload Feed): as many
/// as a first load, whatever the feed holds. Load-more keeps `forYouBatchLimit`.
let forYouRefreshBatchLimit: Int32 = 100

/// What is persisted: the top `maxItems` items, so a relaunch shows the same posts, without the posts disliked here
/// (`droppingMessageIds`, any of a post's messages) and those of the channels hidden here (`droppingPeerIds`): the list
/// keeps the first for their "Post hidden" panels and hides the others for the screen's lifetime, neither of which a
/// relaunch brings back.
func forYouSnapshotItems(_ list: [EngineForYouItem], droppingMessageIds: Set<MessageId>, droppingPeerIds: Set<PeerId>, maxItems: Int) -> [EngineForYouItem] {
    var result: [EngineForYouItem] = []
    for item in list {
        if result.count == maxItems {
            break
        }
        if case let .post(entry) = item {
            if droppingPeerIds.contains(entry.peerId) {
                continue
            }
            if !droppingMessageIds.isEmpty, entry.messageIds.contains(where: droppingMessageIds.contains) {
                continue
            }
        }
        result.append(item)
    }
    return result
}
