import XCTest
@testable import NewsFeedSupport

/// Where a feed's sponsored posts go (layer 236's `first_after_posts` and `posts_between`), and how an ad the user has
/// seen keeps its post (the design of 2026-11-30, "Placement").
final class NewsFeedAdPlacementTests: XCTestCase {
    private func posts(_ count: Int) -> [AnyHashable] {
        return (0 ..< count).map { AnyHashable("p\($0)") }
    }

    private func ad(_ n: UInt8) -> Data {
        return Data([n])
    }

    private func places(_ placements: [NewsAdPlacement]) -> [Int] {
        return placements.map(\.afterPost)
    }

    func testSlotsFollowFirstAfterPostsThenPostsBetween() {
        let placements = newsAdPlacements(posts: self.posts(20), answer: [self.ad(1), self.ad(2), self.ad(3)], slots: NewsAdSlots(firstAfterPosts: 3, postsBetween: 5), shown: [:])
        XCTAssertEqual(placements, [
            NewsAdPlacement(ad: self.ad(1), afterPost: 2),
            NewsAdPlacement(ad: self.ad(2), afterPost: 7),
            NewsAdPlacement(ad: self.ad(3), afterPost: 12)
        ])
    }

    func testAMissingFirstAfterPostsIsPostsBetween() {
        let placements = newsAdPlacements(posts: self.posts(20), answer: [self.ad(1), self.ad(2)], slots: NewsAdSlots(firstAfterPosts: nil, postsBetween: 4), shown: [:])
        XCTAssertEqual(self.places(placements), [3, 7])
    }

    func testZeroFirstAfterPostsIsOne() {
        let placements = newsAdPlacements(posts: self.posts(20), answer: [self.ad(1)], slots: NewsAdSlots(firstAfterPosts: 0, postsBetween: nil), shown: [:])
        XCTAssertEqual(self.places(placements), [0])
    }

    func testNoNumbersPlacesNothing() {
        let placements = newsAdPlacements(posts: self.posts(20), answer: [self.ad(1)], slots: NewsAdSlots(firstAfterPosts: nil, postsBetween: nil), shown: [:])
        XCTAssertEqual(placements, [])
    }

    func testAMissingPostsBetweenPlacesOneAd() {
        let placements = newsAdPlacements(posts: self.posts(20), answer: [self.ad(1), self.ad(2)], slots: NewsAdSlots(firstAfterPosts: 2, postsBetween: nil), shown: [:])
        XCTAssertEqual(placements, [NewsAdPlacement(ad: self.ad(1), afterPost: 1)])
    }

    func testASlotPastTheLastPostIsNotFilled() {
        let placements = newsAdPlacements(posts: self.posts(4), answer: [self.ad(1), self.ad(2)], slots: NewsAdSlots(firstAfterPosts: 3, postsBetween: 5), shown: [:])
        XCTAssertEqual(placements, [NewsAdPlacement(ad: self.ad(1), afterPost: 2)])
    }

    /// Two posts arrive above: the shown ad stays after "p2" (now index 4). Slot 2 is 2 posts from it and slot 7 is 3,
    /// both under `posts_between` (5): the new ad takes slot 12.
    func testAShownAdKeepsItsPostWhenPostsArriveAbove() {
        let posts: [AnyHashable] = ["n0", "n1"] + self.posts(20)
        let shown = [self.ad(1): NewsShownAdAnchor(post: "p2", postAbove: "p1")]
        let placements = newsAdPlacements(posts: posts, answer: [self.ad(1), self.ad(2)], slots: NewsAdSlots(firstAfterPosts: 3, postsBetween: 5), shown: shown)
        XCTAssertEqual(placements, [
            NewsAdPlacement(ad: self.ad(1), afterPost: 4),
            NewsAdPlacement(ad: self.ad(2), afterPost: 12)
        ])
    }

    func testAShownAdWhosePostLeavesMovesToThePostAbove() {
        let posts = self.posts(20).filter { $0 != AnyHashable("p5") }
        let shown = [self.ad(1): NewsShownAdAnchor(post: "p5", postAbove: "p4")]
        let placements = newsAdPlacements(posts: posts, answer: [], slots: NewsAdSlots(firstAfterPosts: 3, postsBetween: 5), shown: shown)
        XCTAssertEqual(placements, [NewsAdPlacement(ad: self.ad(1), afterPost: 4)])
    }

    func testAShownAdWithBothPostsGoneIsNotPlaced() {
        let posts = self.posts(20).filter { $0 != AnyHashable("p4") && $0 != AnyHashable("p5") }
        let shown = [self.ad(1): NewsShownAdAnchor(post: "p5", postAbove: "p4")]
        let placements = newsAdPlacements(posts: posts, answer: [], slots: NewsAdSlots(firstAfterPosts: 3, postsBetween: 5), shown: shown)
        XCTAssertEqual(placements, [])
    }

    /// B's post left, and the post above it is A's: one ad per post, and A, on its own post, keeps it.
    func testTwoShownAdsNeverShareAPost() {
        let posts = self.posts(20).filter { $0 != AnyHashable("p6") }
        let shown = [
            self.ad(1): NewsShownAdAnchor(post: "p5", postAbove: "p4"),
            self.ad(2): NewsShownAdAnchor(post: "p6", postAbove: "p5")
        ]
        let placements = newsAdPlacements(posts: posts, answer: [], slots: NewsAdSlots(firstAfterPosts: 3, postsBetween: 5), shown: shown)
        XCTAssertEqual(placements, [NewsAdPlacement(ad: self.ad(1), afterPost: 5)])
    }

    /// A was seen and is no longer in the answer: it stays. B was never seen and is gone with the old answer; the new
    /// answer's C takes the next slot far enough from A.
    func testANewerAnswerReplacesOnlyUnshownAds() {
        let shown = [self.ad(1): NewsShownAdAnchor(post: "p2", postAbove: "p1")]
        let placements = newsAdPlacements(posts: self.posts(20), answer: [self.ad(3)], slots: NewsAdSlots(firstAfterPosts: 3, postsBetween: 5), shown: shown)
        XCTAssertEqual(placements, [
            NewsAdPlacement(ad: self.ad(1), afterPost: 2),
            NewsAdPlacement(ad: self.ad(3), afterPost: 7)
        ])
    }

    func testAnAdAlreadyShownIsNotPlacedTwice() {
        let shown = [self.ad(1): NewsShownAdAnchor(post: "p2", postAbove: "p1")]
        let placements = newsAdPlacements(posts: self.posts(20), answer: [self.ad(1)], slots: NewsAdSlots(firstAfterPosts: 3, postsBetween: 5), shown: shown)
        XCTAssertEqual(placements, [NewsAdPlacement(ad: self.ad(1), afterPost: 2)])
    }

    func testShownAnchorsFollowTheLastPlacement() {
        let placements = [
            NewsAdPlacement(ad: self.ad(1), afterPost: 0),
            NewsAdPlacement(ad: self.ad(2), afterPost: 3),
            NewsAdPlacement(ad: self.ad(3), afterPost: 8)
        ]
        let anchors = newsShownAdAnchors(placements: placements, posts: self.posts(20), shown: [self.ad(1), self.ad(2)])
        XCTAssertEqual(anchors, [
            self.ad(1): NewsShownAdAnchor(post: "p0", postAbove: nil),
            self.ad(2): NewsShownAdAnchor(post: "p3", postAbove: "p2")
        ])
    }
}
