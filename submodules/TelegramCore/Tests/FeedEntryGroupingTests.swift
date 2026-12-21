import XCTest
import Postbox
@testable import TelegramCore

final class FeedEntryGroupingTests: XCTestCase {
    private let channelA = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(1))
    private let channelB = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(2))

    private func message(_ peerId: PeerId, _ id: Int32, date: Int32, group: Int64? = nil) -> FeedPageMessage {
        return FeedPageMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: date, groupingKey: group)
    }

    func testPositionsOrderByDateThenPeerThenId() {
        let older = EngineFeedPosition(date: 100, peerId: self.channelB, id: 9)
        let sameSecondLowerPeer = EngineFeedPosition(date: 200, peerId: self.channelA, id: 50)
        let sameSecondHigherPeer = EngineFeedPosition(date: 200, peerId: self.channelB, id: 1)
        let sameSecondHigherId = EngineFeedPosition(date: 200, peerId: self.channelB, id: 2)
        XCTAssertEqual([sameSecondHigherId, older, sameSecondHigherPeer, sameSecondLowerPeer].sorted(), [older, sameSecondLowerPeer, sameSecondHigherPeer, sameSecondHigherId])
    }

    func testAlbumBecomesOneEntryAtItsNewestMessage() {
        let entries = groupFeedMessages([self.message(self.channelA, 10, date: 300, group: 7), self.message(self.channelA, 11, date: 301, group: 7), self.message(self.channelB, 5, date: 299)])
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].messageIds.map(\.id), [10, 11])
        XCTAssertEqual(entries[0].position, EngineFeedPosition(date: 301, peerId: self.channelA, id: 11))
        XCTAssertEqual(entries[1].messageIds.map(\.id), [5])
    }

    func testSameGroupingKeyInDifferentChannelsStaysSeparate() {
        let entries = groupFeedMessages([self.message(self.channelA, 10, date: 300, group: 7), self.message(self.channelB, 10, date: 300, group: 7)])
        XCTAssertEqual(entries.count, 2)
    }

    func testMergeDedupesAndSortsNewestFirst() {
        let existing = groupFeedMessages([self.message(self.channelA, 1, date: 100), self.message(self.channelA, 2, date: 200)])
        let page = groupFeedMessages([self.message(self.channelA, 2, date: 200), self.message(self.channelB, 3, date: 300)])
        let merged = mergeFeedEntries(existing, page)
        XCTAssertEqual(merged.map { $0.messageIds.map(\.id) }, [[3], [2], [1]])
    }

    func testMergeJoinsAnAlbumSplitAcrossPages() {
        let existing = groupFeedMessages([self.message(self.channelA, 10, date: 300, group: 7), self.message(self.channelA, 11, date: 300, group: 7)])
        let page = groupFeedMessages([self.message(self.channelA, 12, date: 300, group: 7), self.message(self.channelA, 9, date: 250)])
        let merged = mergeFeedEntries(existing, page)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].messageIds.map(\.id), [10, 11, 12])
        XCTAssertEqual(merged[0].position.id, 12)
    }

    func testReadMarkOnlyMovesForward() {
        let p100 = EngineFeedPosition(date: 100, peerId: self.channelA, id: 1)
        let p200 = EngineFeedPosition(date: 200, peerId: self.channelA, id: 2)
        XCTAssertEqual(advancedFeedReadPosition(current: nil, candidate: p100), p100)
        XCTAssertEqual(advancedFeedReadPosition(current: p100, candidate: p200), p200)
        XCTAssertNil(advancedFeedReadPosition(current: p200, candidate: p100))
        XCTAssertNil(advancedFeedReadPosition(current: p200, candidate: p200))
    }

    /// News opens right after it releases its held requests: the open's revalidation must not send a second first page
    /// while the released initial load runs.
    func testRevalidationWaitsForTheInitialLoad() {
        XCTAssertEqual(addedFeedRevalidation(hasEntries: false, isLoadingInitial: true, hasNewer: false), .none)
        XCTAssertEqual(addedFeedRevalidation(hasEntries: true, isLoadingInitial: true, hasNewer: false), .none)
    }

    func testForYouBatchKeepsServerOrderAndJoinsAlbums() {
        let items = forYouItems(from: [.message(self.message(self.channelB, 5, date: 100)), .interests, .message(self.message(self.channelA, 10, date: 900, group: 3)), .message(self.message(self.channelA, 11, date: 900, group: 3))])
        XCTAssertEqual(items.map(forYouTestDescription), ["5", "interests", "10,11"])
    }

    func testForYouMessageGroupBecomesOneEntryAtItsNewestMessage() {
        let items = forYouItems(from: [.group([self.message(self.channelA, 10, date: 900, group: 3), self.message(self.channelA, 11, date: 901, group: 3)]), .message(self.message(self.channelB, 5, date: 100))])
        XCTAssertEqual(items.map(forYouTestDescription), ["10,11", "5"])
        guard case let .post(entry) = items[0] else {
            XCTFail("expected a post")
            return
        }
        XCTAssertEqual(entry.position, EngineFeedPosition(date: 901, peerId: self.channelA, id: 11))
        XCTAssertEqual(entry.groupingKey, 3)
    }

    // The server says what the group is: its messages are one entry even without a shared grouping key.
    func testForYouMessageGroupWithoutAGroupingKeyIsStillOneEntry() {
        let items = forYouItems(from: [.group([self.message(self.channelA, 10, date: 900), self.message(self.channelA, 11, date: 900)])])
        XCTAssertEqual(items.map(forYouTestDescription), ["10,11"])
    }

    // An album the batch carries partly as a group and partly as a message, in either order, is one entry.
    func testForYouMessageGroupJoinsTheRestOfItsAlbum() {
        let after = forYouItems(from: [.message(self.message(self.channelA, 10, date: 900, group: 3)), .interests, .group([self.message(self.channelA, 11, date: 900, group: 3), self.message(self.channelA, 12, date: 900, group: 3)])])
        XCTAssertEqual(after.map(forYouTestDescription), ["10,11,12", "interests"])
        let before = forYouItems(from: [.group([self.message(self.channelA, 11, date: 900, group: 3)]), .message(self.message(self.channelA, 10, date: 900, group: 3))])
        XCTAssertEqual(before.map(forYouTestDescription), ["10,11"])
    }

    func testForYouMessageGroupJoinsAnEntryThatHasOneOfItsMessages() {
        let items = forYouItems(from: [.message(self.message(self.channelA, 10, date: 900)), .group([self.message(self.channelA, 10, date: 900), self.message(self.channelA, 11, date: 900)])])
        XCTAssertEqual(items.map(forYouTestDescription), ["10,11"])
    }

    func testAppendSkipsKnownPostsAndTheBatchBlockReplacesTheOldOne() {
        let list = forYouItems(from: [.message(self.message(self.channelA, 1, date: 1)), .interests, .message(self.message(self.channelA, 2, date: 2))])
        let batch = forYouItems(from: [.message(self.message(self.channelA, 2, date: 2)), .message(self.message(self.channelB, 3, date: 3)), .interests, .interests])
        XCTAssertEqual(appendingForYouBatch(list, batch).map(forYouTestDescription), ["1", "2", "3", "interests"])
    }

    func testAppendWithoutABlockKeepsTheOldOne() {
        let list = forYouItems(from: [.interests, .message(self.message(self.channelA, 1, date: 1))])
        let batch = forYouItems(from: [.message(self.message(self.channelB, 3, date: 3))])
        XCTAssertEqual(appendingForYouBatch(list, batch).map(forYouTestDescription), ["interests", "1", "3"])
    }

    // A For you batch counts items, not albums, so an album can straddle two batches. Two entries for one
    // album would share the row identity `album-<peer>-<groupingKey>`, which CoreList rejects with a
    // precondition failure, on every launch once persisted.
    func testAppendJoinsAnAlbumSplitAcrossBatches() {
        let list = forYouItems(from: [.message(self.message(self.channelA, 10, date: 300, group: 7)), .message(self.message(self.channelA, 11, date: 300, group: 7))])
        let batch = forYouItems(from: [.message(self.message(self.channelA, 12, date: 300, group: 7)), .message(self.message(self.channelB, 3, date: 3))])
        XCTAssertEqual(appendingForYouBatch(list, batch).map(forYouTestDescription), ["10,11,12", "3"])
    }

    func testPrependJoinsAnAlbumSplitAcrossBatches() {
        let list = forYouItems(from: [.message(self.message(self.channelA, 10, date: 300, group: 7))])
        let batch = forYouItems(from: [.message(self.message(self.channelB, 3, date: 3)), .message(self.message(self.channelA, 11, date: 300, group: 7))])
        XCTAssertEqual(prependingForYouBatch(list, batch).map(forYouTestDescription), ["3", "10,11"])
    }

    func testRefreshReplacesRepeatedPostAndAlbumMemberAttribution() {
        let post = self.message(self.channelA, 1, date: 1)
        let first = self.message(self.channelA, 10, date: 300, group: 7)
        let second = self.message(self.channelA, 11, date: 300, group: 7)
        let list = forYouItems(from: [.message(post), .interests, .group([first, second])], recommendations: [
            post.id: .init(messageId: post.id, id: 551, rank: 1),
            first.id: .init(messageId: first.id, id: 551, rank: 2),
            second.id: .init(messageId: second.id, id: 551, rank: 3),
        ])
        let batch = forYouItems(from: [.message(second), .message(post)], recommendations: [
            second.id: .init(messageId: second.id, id: 552, rank: 1),
            post.id: .init(messageId: post.id, id: 552, rank: 2),
        ])

        let refreshed = prependingForYouBatch(list, batch)
        XCTAssertEqual(refreshed.map(forYouTestDescription), ["1", "interests", "10,11"])
        let attribution = refreshed.flatMap { item -> [EngineFeedRecommendation] in
            guard case let .post(entry) = item else { return [] }
            return entry.recommendations ?? []
        }
        XCTAssertEqual(Set(attribution), Set([
            EngineFeedRecommendation(messageId: post.id, id: 552, rank: 2),
            EngineFeedRecommendation(messageId: first.id, id: 551, rank: 2),
            EngineFeedRecommendation(messageId: second.id, id: 552, rank: 1),
        ]))
        XCTAssertEqual(appendingForYouBatch(list, batch), list)
    }

    func testPrependPutsTheBatchOnTop() {
        let list = forYouItems(from: [.message(self.message(self.channelA, 1, date: 1))])
        let batch = forYouItems(from: [.message(self.message(self.channelB, 3, date: 3))])
        XCTAssertEqual(prependingForYouBatch(list, batch).map(forYouTestDescription), ["3", "1"])
    }

    // A refresh never moves the interests block: the feed's block stays where it was, below the posts it sat among,
    // and the batch's marker is dropped. Only a feed without one takes the batch's, never between the new posts.
    // A load-more keeps the server's placement.
    func testPrependKeepsTheFeedsInterestsBlockWhereItWas() {
        let list = forYouItems(from: [.message(self.message(self.channelA, 1, date: 1)), .interests, .message(self.message(self.channelA, 2, date: 2))])
        let between = forYouItems(from: [.message(self.message(self.channelB, 3, date: 3)), .interests, .message(self.message(self.channelB, 4, date: 4))])
        XCTAssertEqual(prependingForYouBatch(list, between).map(forYouTestDescription), ["3", "4", "1", "interests", "2"])
        let above = forYouItems(from: [.interests, .message(self.message(self.channelB, 3, date: 3))])
        XCTAssertEqual(prependingForYouBatch(list, above).map(forYouTestDescription), ["3", "1", "interests", "2"])
        let noBlock = forYouItems(from: [.message(self.message(self.channelA, 1, date: 1))])
        XCTAssertEqual(prependingForYouBatch(noBlock, between).map(forYouTestDescription), ["3", "4", "interests", "1"])
        XCTAssertEqual(appendingForYouBatch(list, between).map(forYouTestDescription), ["1", "2", "3", "interests", "4"])
    }

    func testPostCountIgnoresTheBlock() {
        XCTAssertEqual(forYouPostCount(forYouItems(from: [.interests, .message(self.message(self.channelA, 1, date: 1))])), 1)
    }

    // An interests block alone is not a feed yet, so the batch after it is still the first one.
    func testTheFirstForYouBatchIsLarger() {
        XCTAssertEqual(forYouBatchLimit(for: []), 100)
        XCTAssertEqual(forYouBatchLimit(for: forYouItems(from: [.interests])), 100)
        XCTAssertEqual(forYouBatchLimit(for: forYouItems(from: [.message(self.message(self.channelA, 1, date: 1))])), 40)
    }

    // A refresh (a pull, the open's, Reload Feed) asks for as many as a first load; load-more stays at 40.
    func testAForYouRefreshAsksForAHundred() {
        XCTAssertEqual(forYouRefreshBatchLimit, 100)
    }

    // An Added feed that loaded empty used to stay empty: the newer probe needs a top entry to page from.
    func testRevalidatingAnEmptyAddedFeedReloadsIt() {
        XCTAssertEqual(addedFeedRevalidation(hasEntries: false, isLoadingInitial: false, hasNewer: false), .reloadInitial)
    }

    func testRevalidatingAnAddedFeedProbesForNewerPosts() {
        XCTAssertEqual(addedFeedRevalidation(hasEntries: true, isLoadingInitial: false, hasNewer: false), .loadNewer)
        // The pill already offers them.
        XCTAssertEqual(addedFeedRevalidation(hasEntries: true, isLoadingInitial: false, hasNewer: true), .none)
    }

    func testRevalidatingDuringTheFirstLoadDoesNothing() {
        XCTAssertEqual(addedFeedRevalidation(hasEntries: false, isLoadingInitial: true, hasNewer: false), .none)
        XCTAssertEqual(addedFeedRevalidation(hasEntries: true, isLoadingInitial: true, hasNewer: false), .none)
    }

    private func posts(_ ids: ClosedRange<Int32>, peer: PeerId? = nil) -> [ForYouBatchElement] {
        return ids.map { .message(self.message(peer ?? self.channelB, $0, date: $0)) }
    }

    // A pull's result replaces the feed when it brought at least a load-more's worth of new posts: the feed keeps the
    // batch's posts where the merged list has them and drops the old posts.
    func testRefreshWithEnoughNewPostsOffersTheBatchAlone() {
        let list = forYouItems(from: self.posts(1 ... 3, peer: self.channelA))
        let batch = forYouItems(from: self.posts(100 ... 139))
        let merge = mergingForYouRefresh(list, batch)
        XCTAssertEqual(merge.items.map(forYouTestDescription), (100 ... 139).map { "\($0)" } + ["1", "2", "3"])
        XCTAssertEqual(merge.replacement?.map(forYouTestDescription), (100 ... 139).map { "\($0)" })
        XCTAssertEqual(merge.replacement.map { Array(merge.items.prefix($0.count)) }, merge.replacement)
    }

    func testRefreshWithTooFewNewPostsOnlyPrepends() {
        let list = forYouItems(from: self.posts(1 ... 3, peer: self.channelA))
        let batch = forYouItems(from: self.posts(100 ... 138))
        let merge = mergingForYouRefresh(list, batch)
        XCTAssertEqual(merge.items.map(forYouTestDescription), (100 ... 138).map { "\($0)" } + ["1", "2", "3"])
        XCTAssertNil(merge.replacement)
    }

    // Repeats of old posts are no new posts: 40 posts with one repeat are 39 new ones. With 40 new ones the repeat stays,
    // in the place the merge left it among the old posts, which go: rows are only dropped, none moves (2026-12-11 on Simulator C,
    // a pull's 31 items repeated 20 posts of the open's refresh 20 s before; dropping them left 11 posts).
    func testRepeatedPostsDoNotCountButStayInTheirPlaces() {
        let list = forYouItems(from: self.posts(1 ... 3, peer: self.channelA))
        let thirtyNineNew = forYouItems(from: [.message(self.message(self.channelA, 2, date: 2))] + self.posts(100 ... 138))
        XCTAssertNil(mergingForYouRefresh(list, thirtyNineNew).replacement)
        let fortyNew = forYouItems(from: [.message(self.message(self.channelA, 2, date: 2))] + self.posts(100 ... 139))
        let merge = mergingForYouRefresh(list, fortyNew)
        XCTAssertEqual(merge.items.map(forYouTestDescription), (100 ... 139).map { "\($0)" } + ["1", "2", "3"])
        XCTAssertEqual(merge.replacement?.map(forYouTestDescription), (100 ... 139).map { "\($0)" } + ["2"])
    }

    // The replacement is taken from the feed as it is then: a load-more's posts that landed below the old ones go with
    // them, and an album a load-more completed stays whole.
    func testTheReplacementIsTakenFromTheFeedAsItIs() {
        let list = forYouItems(from: self.posts(1 ... 2, peer: self.channelA))
        let batch = forYouItems(from: [.message(self.message(self.channelB, 60, date: 60, group: 4))] + self.posts(100 ... 139))
        let merge = mergingForYouRefresh(list, batch)
        guard let keptIds = merge.keptIds else {
            XCTFail("40 new posts")
            return
        }
        let loadMore = forYouItems(from: [.message(self.message(self.channelB, 61, date: 60, group: 4)), .message(self.message(self.channelA, 500, date: 500))])
        let later = appendingForYouBatch(merge.items, loadMore)
        XCTAssertEqual(later.map(forYouTestDescription).suffix(3), ["1", "2", "500"])
        let replaced = forYouItemsReplacedByRefresh(later, keptIds: keptIds)
        XCTAssertEqual(replaced.first.map(forYouTestDescription), "60,61")
        XCTAssertEqual(replaced.count, 41)
    }

    // A replacement drops only posts below the screen: every post up to the last one on screen stays, kept posts on screen
    // do not hold it back, and with no post on screen (nowhere to tell the screen by) it does not happen.
    func testAReplacementOnlyDropsPostsBelowTheScreen() {
        let list = forYouItems(from: self.posts(1 ... 3, peer: self.channelA))
        let batch = forYouItems(from: self.posts(100 ... 139) + [.message(self.message(self.channelA, 3, date: 3))])
        let merge = mergingForYouRefresh(list, batch)
        guard let keptIds = merge.keptIds else {
            XCTFail("40 new posts")
            return
        }
        XCTAssertEqual(merge.items.map(forYouTestDescription), (100 ... 139).map { "\($0)" } + ["1", "2", "3"])
        let id: (PeerId, Int32) -> MessageId = { MessageId(peerId: $0, namespace: Namespaces.Message.Cloud, id: $1) }
        let onlyDropsBelow: (Set<MessageId>) -> Bool = { forYouReplacementOnlyDropsBelowScreen(merge.items, keptIds: keptIds, shownMessageIds: $0) }
        // The pull's posts on screen, the old ones below: they go.
        XCTAssertTrue(onlyDropsBelow([id(self.channelB, 100), id(self.channelB, 101)]))
        XCTAssertTrue(onlyDropsBelow([id(self.channelB, 138), id(self.channelB, 139)]))
        // An old post on screen stays.
        XCTAssertFalse(onlyDropsBelow([id(self.channelB, 139), id(self.channelA, 1)]))
        // A kept repeat on screen below old posts: they are above the screen, perhaps under the header, and stay.
        XCTAssertFalse(onlyDropsBelow([id(self.channelA, 3)]))
        XCTAssertFalse(onlyDropsBelow([id(self.channelB, 139), id(self.channelA, 3)]))
        // Nothing on screen names a post.
        XCTAssertFalse(onlyDropsBelow([]))
        XCTAssertFalse(onlyDropsBelow([id(self.channelA, 999)]))
        XCTAssertEqual(merge.replacement?.map(forYouTestDescription), (100 ... 139).map { "\($0)" } + ["3"])
    }

    // The interests block is never dropped, so one above the screen does not hold a replacement back.
    func testTheInterestsBlockAboveTheScreenDoesNotHoldAReplacementBack() {
        let list: [EngineForYouItem] = forYouItems(from: self.posts(1 ... 2, peer: self.channelA))
        let merge = mergingForYouRefresh(list, forYouItems(from: self.posts(100 ... 139)))
        guard let keptIds = merge.keptIds else {
            XCTFail("40 new posts")
            return
        }
        var items = merge.items
        items.insert(.interests, at: 3)
        let shown: Set<MessageId> = [MessageId(peerId: self.channelB, namespace: Namespaces.Message.Cloud, id: 110)]
        XCTAssertTrue(forYouReplacementOnlyDropsBelowScreen(items, keptIds: keptIds, shownMessageIds: shown))
        XCTAssertEqual(forYouItemsReplacedByRefresh(items, keptIds: keptIds).count, 41)
    }

    // An album counts once, as one post: with 38 posts it makes 39 new posts (40 messages), with 39 it makes 40.
    func testAnAlbumCountsAsOnePost() {
        let list = forYouItems(from: self.posts(1 ... 1, peer: self.channelA))
        let album: [ForYouBatchElement] = [.message(self.message(self.channelA, 50, date: 50, group: 9)), .message(self.message(self.channelA, 51, date: 50, group: 9))]
        XCTAssertNil(mergingForYouRefresh(list, forYouItems(from: album + self.posts(100 ... 137))).replacement)
        XCTAssertEqual(mergingForYouRefresh(list, forYouItems(from: album + self.posts(100 ... 138))).replacement?.first.map(forYouTestDescription), "50,51")
    }

    // The interests block is never dropped: the old feed's, which the merge keeps among the old posts, goes below the new
    // ones; a batch's block on a feed without one stays where the merge put it.
    func testTheReplacementKeepsAnInterestsBlock() {
        let withBlock = forYouItems(from: [.message(self.message(self.channelA, 1, date: 1)), .interests, .message(self.message(self.channelA, 2, date: 2))])
        let plainBatch = forYouItems(from: self.posts(100 ... 139))
        XCTAssertEqual(mergingForYouRefresh(withBlock, plainBatch).replacement?.suffix(2).map(forYouTestDescription), ["139", "interests"])
        let batchWithBlock = forYouItems(from: self.posts(100 ... 119) + [.interests] + self.posts(120 ... 139))
        XCTAssertEqual(mergingForYouRefresh(withBlock, batchWithBlock).replacement?.filter { $0 == .interests }.count, 1)
        XCTAssertEqual(mergingForYouRefresh(withBlock, batchWithBlock).replacement?.last, .interests)
        let withoutBlock = forYouItems(from: self.posts(1 ... 2, peer: self.channelA))
        let above = forYouItems(from: [.interests] + self.posts(100 ... 139))
        XCTAssertEqual(mergingForYouRefresh(withoutBlock, above).replacement?.first, .interests)
        XCTAssertEqual(mergingForYouRefresh(withoutBlock, above).replacement?.count, 41)
        XCTAssertEqual(mergingForYouRefresh(withoutBlock, plainBatch).replacement?.contains(.interests), false)
    }

    func testSnapshotKeepsTheTopItems() {
        let list = forYouItems(from: (1 ... 310).map { .message(self.message(self.channelA, Int32($0), date: Int32($0))) })
        let snapshot = forYouSnapshotItems(list, droppingMessageIds: [], droppingPeerIds: [], maxItems: 300)
        XCTAssertEqual(snapshot.count, 300)
        XCTAssertEqual(snapshot.first.map(forYouTestDescription), "1")
        XCTAssertEqual(snapshot.last.map(forYouTestDescription), "300")
    }

    // A disliked post stays on screen as its "Post hidden" panel but is not stored: after a relaunch it would come back
    // as a post (the review of 2026-12-17).
    func testASnapshotLeavesOutADislikedPost() {
        let list = forYouItems(from: [.message(self.message(self.channelA, 1, date: 1)), .interests, .message(self.message(self.channelA, 2, date: 2)), .message(self.message(self.channelA, 3, date: 3))])
        let snapshot = forYouSnapshotItems(list, droppingMessageIds: [self.id(self.channelA, 2)], droppingPeerIds: [], maxItems: 300)
        XCTAssertEqual(snapshot.map(forYouTestDescription), ["1", "interests", "3"])
    }

    // An album goes by any of its messages: the dislike names the album's first.
    func testASnapshotLeavesOutAnAlbumByAnyOfItsMessages() {
        let album: [ForYouBatchElement] = [.message(self.message(self.channelA, 50, date: 50, group: 9)), .message(self.message(self.channelA, 51, date: 50, group: 9))]
        let list = forYouItems(from: album + [.message(self.message(self.channelA, 60, date: 60))])
        XCTAssertEqual(forYouSnapshotItems(list, droppingMessageIds: [self.id(self.channelA, 51)], droppingPeerIds: [], maxItems: 300).map(forYouTestDescription), ["60"])
        XCTAssertEqual(forYouSnapshotItems(list, droppingMessageIds: [self.id(self.channelA, 50)], droppingPeerIds: [], maxItems: 300).map(forYouTestDescription), ["60"])
    }

    // "Don't show posts from ‹channel›": the channel's other posts, never disliked themselves, stay out of the stored feed
    // as they stay off the screen, so a relaunch does not bring them back (the review of 2026-12-17).
    func testASnapshotLeavesOutAHiddenChannelsPosts() {
        let list = forYouItems(from: [.message(self.message(self.channelA, 1, date: 1)), .message(self.message(self.channelB, 2, date: 2)), .interests, .message(self.message(self.channelA, 3, date: 3))])
        XCTAssertEqual(forYouSnapshotItems(list, droppingMessageIds: [], droppingPeerIds: [self.channelA], maxItems: 300).map(forYouTestDescription), ["2", "interests"])
        XCTAssertEqual(forYouSnapshotItems(list, droppingMessageIds: [self.id(self.channelB, 2)], droppingPeerIds: [self.channelA], maxItems: 300).map(forYouTestDescription), ["interests"])
    }

    // Left out before the limit: the stored feed still holds as many posts.
    func testASnapshotLeavesOutBeforeItsLimit() {
        let list = forYouItems(from: (1 ... 3).map { .message(self.message(self.channelA, Int32($0), date: Int32($0))) })
        XCTAssertEqual(forYouSnapshotItems(list, droppingMessageIds: [self.id(self.channelA, 1)], droppingPeerIds: [], maxItems: 2).map(forYouTestDescription), ["2", "3"])
    }

    private func id(_ peerId: PeerId, _ id: Int32) -> MessageId {
        return MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id)
    }

    // After a dislike the posts below the screen go (the server team, 2026-12-16): everything up to the last post on
    // screen stays.
    func testATailCutKeepsThePostsUpToTheLastOneOnScreen() {
        let items = forYouItems(from: self.posts(1 ... 10))
        let cut = forYouTailCut(items, shownMessageIds: [self.id(self.channelB, 3), self.id(self.channelB, 4)], interestsShown: false)
        XCTAssertEqual(self.describe(cut), "keep 1 2 3 4")
    }

    // The interests block above the last post on screen stays; one below it is part of the unseen tail.
    func testATailCutTakesTheInterestsBlockBelowTheScreenOnly() {
        let above = forYouItems(from: [.message(self.message(self.channelB, 1, date: 1)), .interests] + self.posts(2 ... 4))
        XCTAssertEqual(self.describe(forYouTailCut(above, shownMessageIds: [self.id(self.channelB, 2)], interestsShown: false)), "keep 1 interests 2")
        let below = forYouItems(from: self.posts(1 ... 3) + [.interests] + self.posts(4 ... 4))
        XCTAssertEqual(self.describe(forYouTailCut(below, shownMessageIds: [self.id(self.channelB, 2)], interestsShown: false)), "keep 1 2")
        let last = forYouItems(from: self.posts(1 ... 2) + [.interests])
        XCTAssertEqual(self.describe(forYouTailCut(last, shownMessageIds: [self.id(self.channelB, 2)], interestsShown: false)), "keep 1 2")
    }

    // An interests block the list draws stays, at the feed's end too (the review of 2026-12-16: it went from the screen).
    func testATailCutKeepsTheInterestsBlockOnScreen() {
        let last = forYouItems(from: self.posts(1 ... 2) + [.interests])
        XCTAssertEqual(self.describe(forYouTailCut(last, shownMessageIds: [self.id(self.channelB, 2)], interestsShown: true)), "nothing below")
        let middle = forYouItems(from: self.posts(1 ... 3) + [.interests] + self.posts(4 ... 5))
        XCTAssertEqual(self.describe(forYouTailCut(middle, shownMessageIds: [self.id(self.channelB, 3)], interestsShown: true)), "keep 1 2 3 interests")
    }

    // A dislike's answer cancels a load-more in flight (sent before the dislike: none goes out while one is out) and, with
    // no other dislike to come, asks again in the same step, so its loading row never leaves (the review of 2026-12-16).
    func testADislikeAtTheEndRestartsTheLoadMore() {
        let items = forYouItems(from: self.posts(1 ... 3))
        let outcome = forYouDislikeOutcome(items, shownMessageIds: [self.id(self.channelB, 3)], interestsShown: false, isLoadingMore: true, restartsLoadMore: true)
        XCTAssertEqual(self.describe(outcome), "cancels restarts")
    }

    // Another dislike to come: the load-more waits for its answer.
    func testAnotherDislikeToComeLeavesTheLoadMoreCancelled() {
        let items = forYouItems(from: self.posts(1 ... 3))
        let outcome = forYouDislikeOutcome(items, shownMessageIds: [self.id(self.channelB, 3)], interestsShown: false, isLoadingMore: true, restartsLoadMore: false)
        XCTAssertEqual(self.describe(outcome), "cancels")
    }

    // Nothing below and nothing loading, or no post on screen: nothing changes, so the screen need not ask its edge again.
    func testADislikeThatCutsNothingChangesNothing() {
        let items = forYouItems(from: self.posts(1 ... 3))
        XCTAssertEqual(self.describe(forYouDislikeOutcome(items, shownMessageIds: [self.id(self.channelB, 3)], interestsShown: false, isLoadingMore: false, restartsLoadMore: true)), "no change")
        XCTAssertEqual(self.describe(forYouDislikeOutcome(items, shownMessageIds: [], interestsShown: false, isLoadingMore: true, restartsLoadMore: true)), "no change")
    }

    // A cut takes the posts below the screen, and a load-more it cancelled goes again from the cut feed's end.
    func testACutRestartsTheLoadMoreItCancelled() {
        let items = forYouItems(from: self.posts(1 ... 10))
        XCTAssertEqual(self.describe(forYouDislikeOutcome(items, shownMessageIds: [self.id(self.channelB, 3)], interestsShown: false, isLoadingMore: true, restartsLoadMore: true)), "keep 1 2 3, cancels restarts")
        XCTAssertEqual(self.describe(forYouDislikeOutcome(items, shownMessageIds: [self.id(self.channelB, 3)], interestsShown: false, isLoadingMore: false, restartsLoadMore: true)), "keep 1 2 3")
    }

    private func describe(_ outcome: ForYouDislikeOutcome) -> String {
        guard outcome.changes else {
            return "no change"
        }
        var parts: [String] = []
        if let items = outcome.items {
            parts.append((["keep"] + items.map(forYouTestDescription)).joined(separator: " "))
        }
        var loadMore: [String] = []
        if outcome.cancelsLoadMore {
            loadMore.append("cancels")
        }
        if outcome.restartsLoadMore {
            loadMore.append("restarts")
        }
        if !loadMore.isEmpty {
            parts.append(loadMore.joined(separator: " "))
        }
        return parts.joined(separator: ", ")
    }

    // With no post on screen there is no telling where the screen is: nothing is cut, and a load-more in flight goes on.
    func testATailCutWithNoPostOnScreenKnowsNoScreen() {
        let items = forYouItems(from: self.posts(1 ... 3))
        XCTAssertEqual(self.describe(forYouTailCut(items, shownMessageIds: [], interestsShown: false)), "screen unknown")
        XCTAssertEqual(self.describe(forYouTailCut(items, shownMessageIds: [self.id(self.channelB, 999)], interestsShown: false)), "screen unknown")
    }

    // With the feed's last item on screen there is no tail, but a load-more asked before the dislike still goes (the
    // review of 2026-12-16): its batch would not follow the dislike.
    func testATailCutAtTheFeedsEndHasNothingBelow() {
        let items = forYouItems(from: self.posts(1 ... 3))
        XCTAssertEqual(self.describe(forYouTailCut(items, shownMessageIds: [self.id(self.channelB, 3)], interestsShown: false)), "nothing below")
        XCTAssertEqual(self.describe(forYouTailCut(items, shownMessageIds: [self.id(self.channelB, 1), self.id(self.channelB, 3)], interestsShown: false)), "nothing below")
    }

    func testATailCutKeepsAnAlbumOnScreenWhole() {
        let album: [ForYouBatchElement] = [.message(self.message(self.channelA, 5, date: 5, group: 9)), .message(self.message(self.channelA, 6, date: 5, group: 9))]
        let items = forYouItems(from: album + self.posts(7 ... 8))
        XCTAssertEqual(self.describe(forYouTailCut(items, shownMessageIds: [self.id(self.channelA, 6)], interestsShown: false)), "keep 5,6")
    }

    private func describe(_ cut: ForYouTailCut) -> String {
        switch cut {
        case .screenUnknown:
            return "screen unknown"
        case .nothingBelow:
            return "nothing below"
        case let .keep(items):
            return (["keep"] + items.map(forYouTestDescription)).joined(separator: " ")
        }
    }

    // The pill's fresh feed is the batch alone, the interests block where the batch has it.
    func testAReplacementFeedIsTheBatchAlone() {
        XCTAssertEqual(forYouReplacementItems(batch: forYouItems(from: self.posts(100 ... 102)))?.map(forYouTestDescription), ["100", "101", "102"])
        XCTAssertEqual(forYouReplacementItems(batch: forYouItems(from: [.interests] + self.posts(100 ... 101)))?.map(forYouTestDescription), ["interests", "100", "101"])
    }

    // When For you was last shown, kept beside the stored feed in an entry of its own.
    func testTheLastShownTimeRoundTrips() {
        let shown = CachedForYouShown(time: 1_765_000_000.5)
        XCTAssertEqual(CodableEntry(shown)?.get(CachedForYouShown.self), shown)
        XCTAssertNotEqual(forYouShownCacheEntryId(), forYouFeedCacheEntryId())
    }

    // A batch without posts leaves the feed as it was.
    func testABatchWithoutPostsReplacesNothing() {
        XCTAssertNil(forYouReplacementItems(batch: []))
        XCTAssertNil(forYouReplacementItems(batch: [.interests]))
    }
}

private func forYouTestDescription(_ item: EngineForYouItem) -> String {
    switch item {
    case .interests:
        return "interests"
    case let .post(entry):
        return entry.messageIds.map { "\($0.id)" }.joined(separator: ",")
    }
}
