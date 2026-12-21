import XCTest
import TelegramCore
@testable import NewsFeedSupport

/// How long For you's fresh feed is waited for (the review of 2026-12-16): a request cancelled at 5 s whatever the
/// connection dropped the answers of slow but working links, and every pill tap burnt another batch.
final class NewsForYouReplacementWaitTests: XCTestCase {
    private let requested: Double = 100.0

    /// Connected, the request is waited for up to 30 s.
    func testWhileConnectedTheRequestIsWaitedFor() {
        XCTAssertEqual(newsForYouReplacementWait(requestTime: self.requested, disconnectedSince: nil, now: 100.0), .checkAgain(after: 30.0))
        XCTAssertEqual(newsForYouReplacementWait(requestTime: self.requested, disconnectedSince: nil, now: 112.0), .checkAgain(after: 18.0))
        XCTAssertEqual(newsForYouReplacementWait(requestTime: self.requested, disconnectedSince: nil, now: 130.0), .giveUp)
    }

    /// Without a connection the feed stays after 5 s of it, counted from the request at the earliest.
    func testWithoutAConnectionItGivesUpAfterFiveSeconds() {
        XCTAssertEqual(newsForYouReplacementWait(requestTime: self.requested, disconnectedSince: 50.0, now: 100.0), .checkAgain(after: 5.0))
        XCTAssertEqual(newsForYouReplacementWait(requestTime: self.requested, disconnectedSince: 50.0, now: 105.0), .giveUp)
        XCTAssertEqual(newsForYouReplacementWait(requestTime: self.requested, disconnectedSince: 106.0, now: 109.0), .checkAgain(after: 2.0))
        XCTAssertEqual(newsForYouReplacementWait(requestTime: self.requested, disconnectedSince: 106.0, now: 111.0), .giveUp)
    }

    /// The 30 s limit holds when it comes before the disconnection's 5 s.
    func testTheLimitComesFirst() {
        XCTAssertEqual(newsForYouReplacementWait(requestTime: self.requested, disconnectedSince: 127.0, now: 128.0), .checkAgain(after: 2.0))
    }

    /// `.updating` is connected: a cold launch's sync runs over the connection the request takes.
    func testUpdatingAndOnlineAreConnected() {
        XCTAssertTrue(newsConnectionIsUp(.online(proxyAddress: nil)))
        XCTAssertTrue(newsConnectionIsUp(.updating(proxyAddress: nil)))
        XCTAssertFalse(newsConnectionIsUp(.connecting(proxyAddress: "127.0.0.1", proxyHasConnectionIssues: true)))
        XCTAssertFalse(newsConnectionIsUp(.waitingForNetwork))
    }

    /// The binding's state: a disconnection before the request counts from the request; none is decided before it.
    func testTheWaitStateCountsADisconnectionFromTheRequest() {
        var state = NewsForYouReplacementWaitState()
        state.connectionChanged(isUp: false, now: 50.0)
        XCTAssertNil(state.decision(now: 60.0))
        state.requestSent(now: 100.0)
        XCTAssertEqual(state.decision(now: 100.0), .checkAgain(after: 5.0))
        XCTAssertEqual(state.decision(now: 105.0), .giveUp)
    }

    /// A status that stays down keeps its start; a reconnect starts the count again.
    func testAReconnectStartsTheCountAgain() {
        var state = NewsForYouReplacementWaitState()
        state.requestSent(now: 100.0)
        state.connectionChanged(isUp: false, now: 101.0)
        state.connectionChanged(isUp: false, now: 103.0)
        XCTAssertEqual(state.decision(now: 104.0), .checkAgain(after: 2.0))
        state.connectionChanged(isUp: true, now: 104.0)
        state.connectionChanged(isUp: false, now: 105.0)
        XCTAssertEqual(state.decision(now: 106.0), .checkAgain(after: 4.0))
    }

    func testAnAnsweredRequestIsNotWaitedFor() {
        var state = NewsForYouReplacementWaitState()
        state.requestSent(now: 100.0)
        state.requestEnded()
        XCTAssertNil(state.decision(now: 200.0))
    }

    func testTheLimits() {
        XCTAssertEqual(NewsForYouReplacementWait.disconnectedLimit, 5.0)
        XCTAssertEqual(NewsForYouReplacementWait.limit, 30.0)
    }
}
