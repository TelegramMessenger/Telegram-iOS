import XCTest
import Postbox
@testable import TelegramCore

final class FeedRecommendationVisitTests: XCTestCase {
    private let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(5))
    private let otherChannel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(6))

    private func messageId(_ id: Int32, peerId: PeerId? = nil) -> MessageId {
        return MessageId(peerId: peerId ?? self.channel, namespace: Namespaces.Message.Cloud, id: id)
    }

    // The recommended post is `opened` in its channel, the channel's other posts `neighbour`, all with the post's
    // recommendation; posts of other chats have none.
    func testReadsInTheVisitsChannelCarryItsRecommendation() {
        let post = self.messageId(10)
        let recommendation = EngineFeedRecommendation(messageId: post, id: 99, rank: 4)
        let visit = EngineFeedRecommendationVisit(peerId: self.channel, messageIds: [post], recommendation: recommendation)

        XCTAssertEqual(visit.attribution(for: post), EngineFeedAttribution(recommendation: recommendation, role: .opened))
        XCTAssertEqual(visit.attribution(for: self.messageId(9)), EngineFeedAttribution(recommendation: recommendation, role: .neighbour))
        XCTAssertNil(visit.attribution(for: self.messageId(10, peerId: self.otherChannel)))
    }

    // Every message of a recommended album is the opened post.
    func testAnAlbumsMessagesAreAllTheOpenedPost() {
        let album = [self.messageId(10), self.messageId(11)]
        let visit = EngineFeedRecommendationVisit(peerId: self.channel, messageIds: album, recommendation: EngineFeedRecommendation(messageId: album[0], id: 99, rank: 4))
        XCTAssertEqual(visit.attribution(for: album[1])?.role, .opened)
    }

    func testAVisitEndsAfterMoreThanFiveMinutesInTheBackground() {
        XCTAssertTrue(EngineFeedRecommendationVisit.survivesBackground(duration: 60.0))
        XCTAssertTrue(EngineFeedRecommendationVisit.survivesBackground(duration: 300.0))
        XCTAssertFalse(EngineFeedRecommendationVisit.survivesBackground(duration: 300.5))
    }

    // A chat that closes takes the reads still under way from its tracker (a deinit cannot receive them through
    // `completedMetrics`): they come back ended, with the tracker's surface and the phase's attribution.
    func testEndAllPhasesReturnsTheReadsUnderWay() {
        let post = self.messageId(10)
        let attribution = EngineFeedAttribution(recommendation: EngineFeedRecommendation(messageId: post, id: 99, rank: 4), role: .opened)
        let tracker = MessageReadMetricsTracker(surface: .channel)
        var delivered: [TelegramMessageReadMetric] = []
        let subscription = tracker.completedMetrics.start(next: { metric in
            delivered.append(metric)
        })
        tracker.updateVisibleMessages([MessageReadMetricsTracker.VisibleMessageEntry(messageId: post, visibleTopPx: 0.0, visibleBottomPx: 400.0, postHeightPx: 800.0, viewportHeightPx: 600.0, attribution: attribution)])

        let ended = expectation(description: "the read under way is ended")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            let metrics = tracker.endAllPhases()
            XCTAssertEqual(metrics.count, 1)
            XCTAssertEqual(metrics.first?.messageId, post)
            XCTAssertEqual(metrics.first?.surface, .channel)
            XCTAssertEqual(metrics.first?.attribution, attribution)
            XCTAssertGreaterThanOrEqual(metrics.first?.timeInViewMs ?? 0, 300)
            XCTAssertEqual(metrics.first?.seenRangeRatio ?? 0.0, 0.5, accuracy: 0.0001)
            // Returned, not sent, and not sent again.
            XCTAssertTrue(delivered.isEmpty)
            XCTAssertTrue(tracker.endAllPhases().isEmpty)
            ended.fulfill()
        }
        wait(for: [ended], timeout: 3.0)
        subscription.dispose()
    }
}
