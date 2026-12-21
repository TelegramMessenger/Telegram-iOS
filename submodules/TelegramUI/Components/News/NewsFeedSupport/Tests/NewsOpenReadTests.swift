import XCTest
import TelegramCore
@testable import NewsFeedSupport

final class NewsOpenReadTests: XCTestCase {
    private let channel = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(7))

    private func messageId(_ id: Int32) -> EngineMessage.Id {
        return EngineMessage.Id(peerId: self.channel, namespace: Namespaces.Message.Cloud, id: id)
    }

    private func post(_ id: Int32, album: Int32 = 1) -> EngineForYouItem {
        let ids = (0 ..< album).map { self.messageId(id * 100 + $0) }
        return .post(EngineFeedEntry(position: EngineFeedPosition(date: 1000 - id, peerId: self.channel, id: id * 100), messageIds: ids, groupingKey: album > 1 ? Int64(id) : nil))
    }

    // MARK: The top posts' messages

    func testHeadIsTheFirstPostsMessagesInListOrder() {
        let items: [EngineForYouItem] = [self.post(1), .interests, self.post(2, album: 3), self.post(3), self.post(4)]
        XCTAssertEqual(newsForYouHeadMessageIds(items, postCount: 2), [self.messageId(100), self.messageId(200), self.messageId(201), self.messageId(202)])
    }

    func testHeadOfAShortFeedIsTheWholeFeed() {
        let items: [EngineForYouItem] = [self.post(1), self.post(2)]
        XCTAssertEqual(newsForYouHeadMessageIds(items, postCount: 20), newsForYouMessageIds(items))
    }

    // MARK: Resolution

    func testEveryMessageReadIsFull() {
        let items: [EngineForYouItem] = [self.post(1), self.post(2), self.post(3)]
        XCTAssertEqual(newsForYouResolution(items: items, loadedIds: newsForYouMessageIds(items), acceptsHead: true, headPostCount: 2), .full)
        XCTAssertEqual(newsForYouResolution(items: items, loadedIds: newsForYouMessageIds(items), acceptsHead: false, headPostCount: 2), .full)
    }

    func testTheTopPostsReadShowFirstOnTheFirstRead() {
        let items: [EngineForYouItem] = [self.post(1), self.post(2), self.post(3)]
        let head = newsForYouHeadMessageIds(items, postCount: 2)
        XCTAssertEqual(newsForYouResolution(items: items, loadedIds: head, acceptsHead: true, headPostCount: 2), .head)
    }

    func testTheTopPostsAloneDoNotShowOnceTheWholeFeedWasRead() {
        // A later batch shows whole: showing its top alone would drop the posts on screen below it for a moment.
        let items: [EngineForYouItem] = [self.post(1), self.post(2), self.post(3)]
        let head = newsForYouHeadMessageIds(items, postCount: 2)
        XCTAssertEqual(newsForYouResolution(items: items, loadedIds: head, acceptsHead: false, headPostCount: 2), .unresolved)
    }

    func testAnotherFeedsMessagesAreUnresolved() {
        let old: [EngineForYouItem] = [self.post(1), self.post(2), self.post(3)]
        let refreshed: [EngineForYouItem] = [self.post(9), self.post(1), self.post(2), self.post(3)]
        XCTAssertEqual(newsForYouResolution(items: refreshed, loadedIds: newsForYouMessageIds(old), acceptsHead: true, headPostCount: 2), .unresolved)
        XCTAssertEqual(newsForYouResolution(items: refreshed, loadedIds: newsForYouHeadMessageIds(old, postCount: 2), acceptsHead: true, headPostCount: 2), .unresolved)
    }

    func testNoMessagesForAFeedWithPostsAreUnresolved() {
        let items: [EngineForYouItem] = [self.post(1), self.post(2), self.post(3)]
        XCTAssertEqual(newsForYouResolution(items: items, loadedIds: [], acceptsHead: true, headPostCount: 0), .unresolved)
    }

    func testAnEmptyFeedIsFull() {
        XCTAssertEqual(newsForYouResolution(items: [], loadedIds: [], acceptsHead: true, headPostCount: 2), .full)
        XCTAssertEqual(newsForYouResolution(items: [.interests], loadedIds: [], acceptsHead: true, headPostCount: 2), .full)
    }

    // MARK: The skeleton on screen

    func testOnScreenBeforeTheStoredPostsShowsTheSkeleton() {
        var floor = NewsListSkeletonFloor()
        XCTAssertTrue(floor.showsSkeleton(rowsAreLoading: false, hasDecidedFirstContent: false, isOnScreen: true))
    }

    func testOffScreenBeforeTheStoredPostsShowsNothing() {
        // Stored posts read before News is shown appear as they are, with no skeleton fading out of them.
        var floor = NewsListSkeletonFloor()
        XCTAssertFalse(floor.showsSkeleton(rowsAreLoading: false, hasDecidedFirstContent: false, isOnScreen: false))
    }

    func testStoredPostsShowWithoutTheSkeleton() {
        var floor = NewsListSkeletonFloor()
        XCTAssertFalse(floor.showsSkeleton(rowsAreLoading: false, hasDecidedFirstContent: true, isOnScreen: true))
    }

    func testALoadShowsTheSkeletonOnScreenOrOff() {
        var floor = NewsListSkeletonFloor()
        XCTAssertTrue(floor.showsSkeleton(rowsAreLoading: true, hasDecidedFirstContent: true, isOnScreen: true))
        XCTAssertTrue(floor.showsSkeleton(rowsAreLoading: true, hasDecidedFirstContent: true, isOnScreen: false))
    }

    func testFirstContentDecidedOnceKeepsTheSkeletonOff() {
        // Added's first content is undecided again while a new window's messages load (a revalidation's, a live
        // post's): the list keeps its posts, it does not flash the skeleton over them (2026-12-07).
        var floor = NewsListSkeletonFloor()
        XCTAssertFalse(floor.showsSkeleton(rowsAreLoading: false, hasDecidedFirstContent: true, isOnScreen: false))
        XCTAssertFalse(floor.showsSkeleton(rowsAreLoading: false, hasDecidedFirstContent: false, isOnScreen: true))
        XCTAssertTrue(floor.hasDecidedFirstContent)
    }

    func testTheSkeletonOnScreenGoesWhenTheFirstContentIsDecided() {
        var floor = NewsListSkeletonFloor()
        XCTAssertTrue(floor.showsSkeleton(rowsAreLoading: false, hasDecidedFirstContent: false, isOnScreen: true))
        XCTAssertFalse(floor.hasDecidedFirstContent)
        XCTAssertFalse(floor.showsSkeleton(rowsAreLoading: false, hasDecidedFirstContent: true, isOnScreen: true))
        XCTAssertFalse(floor.showsSkeleton(rowsAreLoading: false, hasDecidedFirstContent: false, isOnScreen: true))
    }
}
