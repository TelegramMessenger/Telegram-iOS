import XCTest
@testable import NewsFeedSupport

/// For you's load-more asked for while a dislike or a refresh holds it (its bottom edge, a Retry): before, a Retry tap
/// showed nothing until the dislike landed or the refresh ended, offline for as long as the connection was gone (the
/// reviews of 2026-12-17).
final class NewsHeldLoadMoreTests: XCTestCase {
    func testAnUnheldAskGoesAtOnce() {
        var held = NewsHeldLoadMore()
        XCTAssertTrue(held.ask(isHeld: false, isAccepted: true))
        XCTAssertFalse(held.isAwaited)
    }

    func testAHeldAskWaitsForTheHoldToEnd() {
        var held = NewsHeldLoadMore()
        XCTAssertFalse(held.ask(isHeld: true, isAccepted: true))
        XCTAssertTrue(held.isAwaited)
        // Another dislike still to come.
        XCTAssertFalse(held.holdEnded(isHeld: true))
        XCTAssertTrue(held.isAwaited)
        XCTAssertTrue(held.holdEnded(isHeld: false))
        XCTAssertFalse(held.isAwaited)
        XCTAssertFalse(held.holdEnded(isHeld: false))
    }

    // One the feed would refuse anyway (exhausted, already loading, a pull's refresh out) is not waited for: its loading
    // row would never end.
    func testAHeldAskTheFeedWouldRefuseIsNotAwaited() {
        var held = NewsHeldLoadMore()
        XCTAssertFalse(held.ask(isHeld: true, isAccepted: false))
        XCTAssertFalse(held.isAwaited)
        XCTAssertFalse(held.holdEnded(isHeld: false))
    }

    // A replacement or a pull takes the rows: the old feed's next batch is not asked for after them.
    func testACancelledAskIsNotSent() {
        var held = NewsHeldLoadMore()
        let _ = held.ask(isHeld: true, isAccepted: true)
        XCTAssertTrue(held.cancel())
        XCTAssertFalse(held.isAwaited)
        XCTAssertFalse(held.holdEnded(isHeld: false))
        XCTAssertFalse(held.cancel())
    }

    // Asked again once nothing holds it, it goes at once and is no longer waited for.
    func testAnUnheldAskEndsAWait() {
        var held = NewsHeldLoadMore()
        let _ = held.ask(isHeld: true, isAccepted: true)
        XCTAssertTrue(held.ask(isHeld: false, isAccepted: true))
        XCTAssertFalse(held.isAwaited)
    }

    // A refresh in flight holds it as a dislike does (Reload Feed's, out offline past its skeleton): a Retry tap
    // meanwhile showed nothing, the feed refusing a load-more while it refreshes (the review of 2026-12-17).
    func testARefreshInFlightHoldsTheLoadMore() {
        XCTAssertTrue(NewsHeldLoadMore.isHeld(dislikeHolds: false, isRefreshing: true, isPulling: false))
        XCTAssertTrue(NewsHeldLoadMore.isHeld(dislikeHolds: true, isRefreshing: false, isPulling: false))
        XCTAssertFalse(NewsHeldLoadMore.isHeld(dislikeHolds: false, isRefreshing: false, isPulling: false))
    }

    // A pull's refresh does not: its result may replace the feed once revealed, dropping a batch that landed before it.
    func testAPullsRefreshDoesNotHoldTheLoadMore() {
        XCTAssertFalse(NewsHeldLoadMore.isHeld(dislikeHolds: false, isRefreshing: true, isPulling: true))
        XCTAssertTrue(NewsHeldLoadMore.isHeld(dislikeHolds: true, isRefreshing: true, isPulling: true))
    }

    // What is waited for: a load-more the feed takes once nothing holds it. A refresh that is no pull's is a hold, not a
    // refusal (the feed's `acceptsLoadMoreBesidesRefresh` leaves refreshing out; tested in TelegramCore's
    // `ForYouFeedStateTests`).
    func testAFeedRefreshingForReloadFeedAcceptsTheLoadMoreOnceItsHoldEnds() {
        XCTAssertTrue(NewsHeldLoadMore.feedAccepts(acceptsBesidesRefresh: true, isRefreshing: true, isPulling: false))
        XCTAssertTrue(NewsHeldLoadMore.feedAccepts(acceptsBesidesRefresh: true, isRefreshing: false, isPulling: false))
    }

    // A pull's refresh that is over, its state not yet taken by the binding (which clears the pull then), holds nothing and
    // refuses nothing: the feed takes the load-more. Refusing any pull dropped a Retry tapped under a dislike's hold.
    func testAPullWhoseRefreshEndedAcceptsTheLoadMore() {
        XCTAssertTrue(NewsHeldLoadMore.feedAccepts(acceptsBesidesRefresh: true, isRefreshing: false, isPulling: true))
    }

    // One already out, an exhausted feed or one not read yet (`acceptsBesidesRefresh` false) would never end the
    // loading row.
    func testAFeedThatCannotLoadMoreRefusesIt() {
        XCTAssertFalse(NewsHeldLoadMore.feedAccepts(acceptsBesidesRefresh: false, isRefreshing: false, isPulling: false))
        XCTAssertFalse(NewsHeldLoadMore.feedAccepts(acceptsBesidesRefresh: false, isRefreshing: true, isPulling: false))
    }

    // A pull's refresh holds nothing (`isHeld`) and the feed refuses a load-more while it refreshes: one asked then while a
    // dislike holds it is not awaited. Awaited, it showed as loading and vanished unsent when the dislike ended before
    // the pull's refresh (the review of 2026-12-17); the bottom edge is asked again when the refresh ends.
    func testAPullsRefreshRefusesTheLoadMore() {
        XCTAssertFalse(NewsHeldLoadMore.feedAccepts(acceptsBesidesRefresh: true, isRefreshing: true, isPulling: true))
        var held = NewsHeldLoadMore()
        let isHeld = NewsHeldLoadMore.isHeld(dislikeHolds: true, isRefreshing: true, isPulling: true)
        XCTAssertFalse(held.ask(isHeld: isHeld, isAccepted: NewsHeldLoadMore.feedAccepts(acceptsBesidesRefresh: true, isRefreshing: true, isPulling: true)))
        XCTAssertFalse(held.isAwaited)
    }

    // Every state the binding takes that is not refreshing may end a refresh's hold: it asks the hold again
    // (`holdEnded`, by the feed's state as it is then). One still refreshing, or none awaited, asks nothing.
    func testAStateNotRefreshingAsksWhetherTheHoldEnded() {
        var held = NewsHeldLoadMore()
        XCTAssertFalse(held.stateMayEndHold(isRefreshing: false))
        let _ = held.ask(isHeld: true, isAccepted: true)
        XCTAssertFalse(held.stateMayEndHold(isRefreshing: true))
        XCTAssertTrue(held.stateMayEndHold(isRefreshing: false))
        let _ = held.holdEnded(isHeld: false)
        XCTAssertFalse(held.stateMayEndHold(isRefreshing: false))
    }
}
