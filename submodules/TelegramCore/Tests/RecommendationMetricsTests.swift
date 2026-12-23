import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class RecommendationMetricsTests: XCTestCase {
    private let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(77))

    private func entry(id: Int32, height: CGFloat = 1_000, seen: CGFloat = 250) -> MessageReadMetricsTracker.VisibleMessageEntry {
        let message = MessageId(peerId: self.peer, namespace: Namespaces.Message.Cloud, id: id)
        let attribution = EngineFeedAttribution(recommendation: EngineFeedRecommendation(messageId: message, id: 551, rank: id), role: .preview)
        return .init(messageId: message, visibleTopPx: 0, visibleBottomPx: seen, postHeightPx: height, viewportHeightPx: 500, attribution: attribution)
    }

    func testPreviewUsesFullHeightAndCarriesPhaseAttribution() {
        let tracker = MessageReadMetricsTracker(surface: .feed)
        // Post 2 has no measured height: it sends no read (every entry is measured, reads.md §5).
        let complete = expectation(description: "read metrics")
        let subscription = tracker.completedMetrics.start(next: { metric in
            XCTAssertGreaterThanOrEqual(metric.timeInViewMs, 300)
            XCTAssertEqual(metric.attribution?.recommendation.id, 551)
            XCTAssertEqual(metric.attribution?.recommendation.rank, metric.messageId.id)
            XCTAssertEqual(metric.attribution?.role, .preview)
            XCTAssertEqual(metric.surface, .feed)
            XCTAssertNotNil(metric.eventTime)
            if metric.messageId.id == 1 {
                XCTAssertEqual(metric.heightToViewportRatio, 2)
                XCTAssertEqual(metric.seenRangeRatio, 0.25)
                if ProcessInfo.processInfo.environment["NEWS_TELEMETRY_PROOF"] == "1" {
                    print("NEWS_PROOF|Preview read|recommendation_id=551  rank=1  role=preview  surface=feed")
                    print("NEWS_PROOF|Full-height ratios|250 px seen / 1,000 px post / 500 px viewport → 250 and 2,000 permille")
                }
            } else {
                XCTFail("an entry with no height sent a read")
            }
            complete.fulfill()
        })
        tracker.updateVisibleMessages([self.entry(id: 1), self.entry(id: 2, height: 0)])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            tracker.finalizeAll()
        }
        wait(for: [complete], timeout: 3)
        subscription.dispose()
    }

    func testCollapsedGapIsExcludedFromSeenRange() {
        let tracker = MessageReadMetricsTracker(surface: .feed)
        let complete = expectation(description: "collapsed preview read metric")
        let entry = self.entry(id: 1)
        let subscription = tracker.completedMetrics.start(next: { metric in
            XCTAssertEqual(metric.seenRangeRatio, 0.3)
            complete.fulfill()
        })
        tracker.updateVisibleMessages([.init(messageId: entry.messageId, visibleTopPx: 0, visibleBottomPx: 300, postHeightPx: 1_000, viewportHeightPx: 500, attribution: entry.attribution, visibleRanges: [0..<200, 850..<950])])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            tracker.finalizeAll()
        }
        wait(for: [complete], timeout: 3)
        subscription.dispose()
    }

    // Leaving ends the read and sends it; the return starts a new one. The time away is in neither.
    func testShortPhasesDiscardedAndBackgroundDoesNotCount() {
        let tracker = MessageReadMetricsTracker(surface: .feed)
        let complete = expectation(description: "the longer post's read before and after the background")
        complete.expectedFulfillmentCount = 2
        let entry = self.entry(id: 2)
        let subscription = tracker.completedMetrics.start(next: { metric in
            XCTAssertEqual(metric.messageId.id, 2)
            XCTAssertGreaterThanOrEqual(metric.timeInViewMs, 300)
            XCTAssertLessThan(metric.timeInViewMs, 1_000)
            complete.fulfill()
        })
        tracker.updateVisibleMessages([self.entry(id: 1), entry])
        tracker.updateVisibleMessages([entry])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            tracker.setIsActive(false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                tracker.setIsActive(true)
                tracker.updateVisibleMessages([entry])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    tracker.finalizeAll()
                }
            }
        }
        wait(for: [complete], timeout: 4)
        subscription.dispose()
    }
}
