import Foundation
import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore

private let getFeed = "feed.getFeed"

/// The server's Added feed, created held (News loaded before it is shown, the tab bar's preload): it reads what is
/// stored and publishes it, but sends nothing until it is released.
final class AddedFeedHoldTests: StateSyncTestCase {
    /// Nothing stored: the feed publishes that its cache is read while its first page waits for the release, so the
    /// page shows its loading placeholders (`didLoadSnapshot`, still loading) rather than staying blank; the release
    /// then sends the first page.
    func testAHeldFeedWithNothingStoredShowsItIsLoadingAndSendsNothingUntilReleased() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let services = AddedFeedServices(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, addUpdates: { _ in })
        let queue = Queue()
        var feed: AddedFeedContextImpl?
        queue.sync {
            feed = AddedFeedContextImpl(queue: queue, services: services, filterId: 0, requestsHeld: true)
        }
        guard let stateSignal = feed?.stateSignal else {
            XCTFail("no feed")
            return
        }
        let states = self.fixture.observe(stateSignal)
        states.wait { $0.contains(where: { $0.didLoadSnapshot && $0.isLoadingInitial && $0.entries.isEmpty }) }

        XCTAssertFalse(self.server.waitForRequest(getFeed, count: 1, timeout: 1.0), "a held feed sent a request: \(self.server.requestNames)")

        queue.async {
            feed?.releaseRequests()
        }
        XCTAssertTrue(self.server.waitForRequest(getFeed, count: 1), "the released feed sent no first page: \(self.server.requestNames)")

        queue.sync {
            feed = nil
        }
    }
}
