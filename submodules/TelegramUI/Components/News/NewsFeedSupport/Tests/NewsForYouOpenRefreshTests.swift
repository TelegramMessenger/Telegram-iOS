import XCTest
import CoreGraphics
@testable import NewsFeedSupport

/// For you's refresh when the feed opens, and the New posts pill's count of what it brought.
final class NewsForYouOpenRefreshTests: XCTestCase {
    private let now: Double = 1_000_000.0

    private func decide(didLoadSnapshot: Bool = true, hasPosts: Bool = true, isRefreshing: Bool = false, isRefreshOwned: Bool = false, isReloading: Bool = false, lastRefreshAgo: Double? = nil) -> NewsForYouOpenRefresh {
        return newsForYouOpenRefresh(didLoadSnapshot: didLoadSnapshot, hasPosts: hasPosts, isRefreshing: isRefreshing, isRefreshOwned: isRefreshOwned, isReloading: isReloading, lastRefreshTime: lastRefreshAgo.map { self.now - $0 }, now: self.now)
    }

    // The first open after launch: nothing has refreshed the feed yet.
    func testTheFirstOpenAfterLaunchRefreshes() {
        XCTAssertEqual(self.decide(), .refresh)
    }

    // The first open usually comes before the cached feed is read: the refresh waits for it instead of being lost.
    func testWaitsUntilTheCachedFeedIsRead() {
        XCTAssertEqual(self.decide(didLoadSnapshot: false), .wait)
        XCTAssertEqual(self.decide(didLoadSnapshot: false, hasPosts: false), .wait)
    }

    // An empty cache's first batch is the feed's own load-more; a refresh would race it (and without the server's feed
    // clear the error row's error). That load is the open's refresh.
    func testAFeedWithoutPostsIsLeftToItsOwnLoad() {
        XCTAssertEqual(self.decide(hasPosts: false), .firstLoad)
        XCTAssertEqual(self.decide(hasPosts: false, lastRefreshAgo: 60.0), .firstLoad)
    }

    // The feed runs one refresh at a time: a pull's, a reload's or an earlier open's.
    func testARefreshInFlightIsNotRepeated() {
        XCTAssertEqual(self.decide(isRefreshing: true), .skip)
        XCTAssertEqual(self.decide(isRefreshOwned: true), .skip)
        XCTAssertEqual(self.decide(isReloading: true), .skip)
    }

    // Later opens refresh only once ten minutes have passed since the last refresh.
    func testLaterOpensWaitTenMinutes() {
        XCTAssertEqual(NewsForYouOpenRefresh.interval, 600.0)
        XCTAssertEqual(self.decide(lastRefreshAgo: 0.0), .skip)
        XCTAssertEqual(self.decide(lastRefreshAgo: 599.0), .skip)
        XCTAssertEqual(self.decide(lastRefreshAgo: 600.0), .refresh)
        XCTAssertEqual(self.decide(lastRefreshAgo: 3600.0), .refresh)
    }

    // A clock set back past the last refresh would otherwise hold the feed for as long as it was set back.
    func testAClockSetBackCountsAsElapsed() {
        XCTAssertEqual(self.decide(lastRefreshAgo: -30.0), .refresh)
    }

    // MARK: The pill's count

    private func rows(_ count: Int, firstTop: CGFloat, height: CGFloat = 100.0) -> [(index: Int, frame: CGRect)] {
        return (0 ..< count).map { index in
            (index, CGRect(x: 0.0, y: firstTop + CGFloat(index) * height, width: 390.0, height: height))
        }
    }

    private let viewport = CGRect(x: 0.0, y: 100.0, width: 390.0, height: 600.0)

    // The batch went in above the screen, which stayed put: all of it is above, none of it seen.
    func testABatchInsertedAboveTheScreenIsCountedWhole() {
        var newPosts = NewsForYouNewPosts()
        newPosts.add(["a", "b", "c"])
        let identities: [AnyHashable] = ["a", "b", "c", "x", "y", "z"]
        // The old first post rests at the top inset; the new ones are above it.
        let rows = self.rows(6, firstTop: -200.0)
        newPosts.noteVisible(identities: identities, rows: rows, viewport: self.viewport)
        XCTAssertEqual(newPosts.countAbove(identities: identities, rows: rows, viewport: self.viewport), 3)
    }

    // Scrolling up through them sees them from the bottom up, as Added reads: a post whole on screen is seen, and so is
    // every new post below it. A post cut by the top edge is neither counted nor seen yet.
    func testScrollingUpSeesThemFromTheBottomUp() {
        var newPosts = NewsForYouNewPosts()
        newPosts.add(["a", "b", "c"])
        let identities: [AnyHashable] = ["a", "b", "c", "x", "y", "z"]
        // "a" is above the screen, "b" is cut by the top edge, "c" is whole.
        let rows = self.rows(6, firstTop: -50.0)
        newPosts.noteVisible(identities: identities, rows: rows, viewport: self.viewport)
        XCTAssertEqual(newPosts.unseen, ["a", "b"])
        XCTAssertEqual(newPosts.countAbove(identities: identities, rows: rows, viewport: self.viewport), 1)
        // Scrolling back down does not count a seen post again.
        let lower = self.rows(6, firstTop: -400.0)
        newPosts.noteVisible(identities: identities, rows: lower, viewport: self.viewport)
        XCTAssertEqual(newPosts.countAbove(identities: identities, rows: lower, viewport: self.viewport), 2)
    }

    // At the top every new post is on screen or below it: the pill goes.
    func testAtTheTopNothingIsLeft() {
        var newPosts = NewsForYouNewPosts()
        newPosts.add(["a", "b", "c"])
        let identities: [AnyHashable] = ["a", "b", "c", "x", "y", "z"]
        let rows = self.rows(6, firstTop: 100.0)
        newPosts.noteVisible(identities: identities, rows: rows, viewport: self.viewport)
        XCTAssertTrue(newPosts.unseen.isEmpty)
        XCTAssertEqual(newPosts.countAbove(identities: identities, rows: rows, viewport: self.viewport), 0)
    }

    // A post that left the feed (hidden, or its channel's) is no longer counted.
    func testAPostNoLongerInTheFeedIsNotCounted() {
        var newPosts = NewsForYouNewPosts()
        newPosts.add(["a", "b", "c"])
        let identities: [AnyHashable] = ["a", "c", "x", "y", "z"]
        let rows = self.rows(5, firstTop: -100.0)
        newPosts.noteVisible(identities: identities, rows: rows, viewport: self.viewport)
        XCTAssertEqual(newPosts.unseen, ["a", "c"])
        XCTAssertEqual(newPosts.countAbove(identities: identities, rows: rows, viewport: self.viewport), 2)
    }

    // Kept, a post that left the feed would stay unseen with the pill at nothing, and opening would never fetch again.
    func testAtTheTopAPostThatLeftTheFeedIsNotLeftUnseen() {
        var newPosts = NewsForYouNewPosts()
        newPosts.add(["a", "b", "c"])
        let identities: [AnyHashable] = ["a", "c", "x", "y", "z"]
        let rows = self.rows(5, firstTop: 100.0)
        newPosts.noteVisible(identities: identities, rows: rows, viewport: self.viewport)
        XCTAssertTrue(newPosts.unseen.isEmpty)
    }

    // A first post taller than the screen has no row above it to be whole on screen first: at the list's top it is
    // seen all the same, or it would stay unseen and opening would never fetch again.
    func testATallFirstPostIsSeenAtTheTop() {
        var newPosts = NewsForYouNewPosts()
        newPosts.add(["a", "b"])
        let identities: [AnyHashable] = ["a", "b", "x"]
        let rows = self.rows(3, firstTop: 100.0, height: 900.0)
        newPosts.noteVisible(identities: identities, rows: rows, viewport: self.viewport)
        XCTAssertTrue(newPosts.unseen.isEmpty)
    }

    // A row taller than the screen: nothing more is seen, but a post that left the feed still goes.
    func testWithNoRowWholeOnScreenOnlyWhatLeftGoes() {
        var newPosts = NewsForYouNewPosts()
        newPosts.add(["a", "b"])
        let identities: [AnyHashable] = ["a", "x"]
        let rows = self.rows(2, firstTop: -100.0, height: 900.0)
        newPosts.noteVisible(identities: identities, rows: rows, viewport: self.viewport)
        XCTAssertEqual(newPosts.unseen, ["a"])
    }
}
