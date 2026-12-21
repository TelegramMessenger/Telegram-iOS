import XCTest
@testable import TelegramCore

/// `acceptsLoadMoreBesidesRefresh` is the part of `ForYouFeedContext.loadMore()`'s guard that a caller waiting out a
/// refresh shares with it (News's held load-more, `NewsHeldLoadMore.feedAccepts`): a snapshot read, no load-more out,
/// the feed not exhausted. A refresh in flight is not in it, and neither is an error (a Retry asks again).
final class ForYouFeedStateTests: XCTestCase {
    private func state(didLoadSnapshot: Bool = true, isLoadingMore: Bool = false, isRefreshing: Bool = false, isExhausted: Bool = false, hasError: Bool = false) -> ForYouFeedContext.State {
        return ForYouFeedContext.State(items: [], isLoadingMore: isLoadingMore, isRefreshing: isRefreshing, isExhausted: isExhausted, hasError: hasError, didLoadSnapshot: didLoadSnapshot, lastShownTime: nil)
    }

    func testAReadFeedWithNothingOutAcceptsALoadMore() {
        XCTAssertTrue(self.state().acceptsLoadMoreBesidesRefresh)
    }

    func testAFeedNotReadYetRefusesALoadMore() {
        XCTAssertFalse(self.state(didLoadSnapshot: false).acceptsLoadMoreBesidesRefresh)
    }

    func testAFeedLoadingMoreRefusesALoadMore() {
        XCTAssertFalse(self.state(isLoadingMore: true).acceptsLoadMoreBesidesRefresh)
    }

    func testAnExhaustedFeedRefusesALoadMore() {
        XCTAssertFalse(self.state(isExhausted: true).acceptsLoadMoreBesidesRefresh)
    }

    // `loadMore()` refuses a refreshing feed on its own: a caller waiting the refresh out reads the rest.
    func testARefreshDoesNotDecideIt() {
        XCTAssertTrue(self.state(isRefreshing: true).acceptsLoadMoreBesidesRefresh)
    }

    func testAnErrorDoesNotDecideIt() {
        XCTAssertTrue(self.state(hasError: true).acceptsLoadMoreBesidesRefresh)
    }
}
