import XCTest
@testable import NewsFeedSupport

/// What opening For you shows, by the time since it was last shown (the server team, 2026-12-16): as it was, the stored
/// feed with the New posts pill offering a fresh one, or a fresh feed straight away.
final class NewsForYouOpeningTests: XCTestCase {
    private let now: Double = 1_000_000.0

    private func decide(didLoadSnapshot: Bool = true, hasPosts: Bool = true, isRefreshBusy: Bool = false, isShown: Bool = false, shownAgo: Double?, mayReplace: Bool = true) -> NewsForYouOpening {
        return newsForYouOpening(didLoadSnapshot: didLoadSnapshot, hasPosts: hasPosts, isRefreshBusy: isRefreshBusy, isShown: isShown, lastShownTime: shownAgo.map { self.now - $0 }, now: self.now, mayReplace: mayReplace, keepInterval: 600.0, replaceInterval: 3600.0)
    }

    /// An open while For you is on screen (its tab tapped again) keeps the feed: the last stop measures no time away from a
    /// feed being read (the review of 2026-12-16). Before the stored feed is read it still waits.
    func testAnOpenWhileShownKeeps() {
        XCTAssertEqual(self.decide(isShown: true, shownAgo: 7200.0), .keep)
        XCTAssertEqual(self.decide(isShown: true, shownAgo: nil), .keep)
        XCTAssertEqual(self.decide(didLoadSnapshot: false, isShown: true, shownAgo: 7200.0), .wait)
    }

    /// Only what holds the rows on screen keeps an open from deciding: a pull, its held snapshot, Reload Feed's skeleton, a
    /// fresh feed. A refresh nothing waits for any more (Reload Feed's, still out offline after its 5 s) does not: it kept
    /// every open as it was for as long as it was out (the review of 2026-12-16).
    func testOnlyWhatHoldsTheRowsIsBusy() {
        XCTAssertFalse(newsForYouOpeningIsBusy(isPulling: false, holdsPullSnapshot: false, reloadShowsSkeleton: false, isReplacing: false))
        XCTAssertTrue(newsForYouOpeningIsBusy(isPulling: true, holdsPullSnapshot: false, reloadShowsSkeleton: false, isReplacing: false))
        XCTAssertTrue(newsForYouOpeningIsBusy(isPulling: false, holdsPullSnapshot: true, reloadShowsSkeleton: false, isReplacing: false))
        XCTAssertTrue(newsForYouOpeningIsBusy(isPulling: false, holdsPullSnapshot: false, reloadShowsSkeleton: true, isReplacing: false))
        XCTAssertTrue(newsForYouOpeningIsBusy(isPulling: false, holdsPullSnapshot: false, reloadShowsSkeleton: false, isReplacing: true))
    }

    func testBeforeTheStoredFeedIsReadItWaits() {
        XCTAssertEqual(self.decide(didLoadSnapshot: false, shownAgo: 7200.0), .wait)
    }

    func testAFeedWithoutPostsLoadsItself() {
        XCTAssertEqual(self.decide(hasPosts: false, shownAgo: 7200.0), .firstLoad)
    }

    func testUnderTenMinutesKeepsTheFeed() {
        XCTAssertEqual(self.decide(shownAgo: 0.0), .keep)
        XCTAssertEqual(self.decide(shownAgo: 599.0), .keep)
    }

    func testFromTenMinutesToAnHourOffersAFreshFeed() {
        XCTAssertEqual(self.decide(shownAgo: 600.0), .offerFresh)
        XCTAssertEqual(self.decide(shownAgo: 3599.0), .offerFresh)
    }

    /// From an hour the stored feed is not shown at all, unless the open may only offer (Back from a screen pushed over
    /// News, whose pop shows the old feed already).
    func testFromAnHourReplaces() {
        XCTAssertEqual(self.decide(shownAgo: 3600.0), .replace)
        XCTAssertEqual(self.decide(shownAgo: 86400.0), .replace)
        XCTAssertEqual(self.decide(shownAgo: 3600.0, mayReplace: false), .offerFresh)
    }

    /// No time (the first open after this update) and a time ahead of the clock (set back) count as long ago.
    func testNoTimeOrATimeAheadCountsAsLongAgo() {
        XCTAssertEqual(self.decide(shownAgo: nil), .replace)
        XCTAssertEqual(self.decide(shownAgo: -5.0), .replace)
        XCTAssertEqual(self.decide(shownAgo: nil, mayReplace: false), .offerFresh)
    }

    /// A pull, a reload or a replacement under way already brings the feed's head: the open leaves it to them.
    func testABusyFeedKeeps() {
        XCTAssertEqual(self.decide(isRefreshBusy: true, shownAgo: 7200.0), .keep)
    }

    func testTheIntervals() {
        XCTAssertEqual(NewsForYouOpening.keepInterval, 600.0)
        XCTAssertEqual(NewsForYouOpening.replaceInterval, 3600.0)
    }
}
