import XCTest
import TelegramCore
@testable import NewsFeedSupport

final class NewsFeedAnalyticsTests: XCTestCase {
    private let channel = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(5))

    private func messageId(_ id: Int32) -> EngineMessage.Id {
        return EngineMessage.Id(peerId: self.channel, namespace: Namespaces.Message.Cloud, id: id)
    }

    // Every row is measured as it shows (P3): a card or a cut text by its own height.
    func testEveryLayoutIsMeasured() {
        let viewport = CGRect(x: 0.0, y: 100.0, width: 390.0, height: 600.0)
        let rows = [
            NewsReadMetricsRow(messageId: self.messageId(1), frame: CGRect(x: 0.0, y: 50.0, width: 390.0, height: 200.0), layout: .whole),
            NewsReadMetricsRow(messageId: self.messageId(2), frame: CGRect(x: 0.0, y: 250.0, width: 390.0, height: 120.0), layout: .card)
        ]
        let entries = newsReadMetricsEntries(rows: rows, viewport: viewport, recommendation: { _ in nil })
        XCTAssertEqual(entries.map(\.messageId), [self.messageId(1), self.messageId(2)])
        // The first row's top 50 pt are under the header.
        XCTAssertEqual(entries[0].visibleTopPx, 50.0)
        XCTAssertEqual(entries[0].visibleBottomPx, 200.0)
        XCTAssertEqual(entries[0].postHeightPx, 200.0)
        XCTAssertEqual(entries[0].viewportHeightPx, 600.0)
        XCTAssertEqual(entries[1].postHeightPx, 120.0)
    }

    func testRowsOutsideTheViewportAreNotOnScreen() {
        let viewport = CGRect(x: 0.0, y: 100.0, width: 390.0, height: 600.0)
        let rows = [
            NewsReadMetricsRow(messageId: self.messageId(1), frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 100.0), layout: .whole),
            NewsReadMetricsRow(messageId: self.messageId(2), frame: CGRect(x: 0.0, y: 700.0, width: 390.0, height: 100.0), layout: .whole)
        ]
        XCTAssertTrue(newsReadMetricsEntries(rows: rows, viewport: viewport, recommendation: { _ in nil }).isEmpty)
    }

    // A row is in view while half of it shows, or half of the viewport for a row taller than it.
    func testARowIsInViewWhileHalfOfItShows() {
        let viewport = CGRect(x: 0.0, y: 100.0, width: 390.0, height: 600.0)
        let rows = [
            // A card peeking 36 pt out of 120 above the tab bar, and one showing 60 of 120.
            NewsReadMetricsRow(messageId: self.messageId(1), frame: CGRect(x: 0.0, y: 664.0, width: 390.0, height: 120.0), layout: .card),
            NewsReadMetricsRow(messageId: self.messageId(2), frame: CGRect(x: 0.0, y: 40.0, width: 390.0, height: 120.0), layout: .card),
            // Posts of two screens: 299 and 300 pt of them on screen.
            NewsReadMetricsRow(messageId: self.messageId(3), frame: CGRect(x: 0.0, y: -801.0, width: 390.0, height: 1200.0), layout: .whole),
            NewsReadMetricsRow(messageId: self.messageId(4), frame: CGRect(x: 0.0, y: 400.0, width: 390.0, height: 1200.0), layout: .whole)
        ]
        let entries = newsReadMetricsEntries(rows: rows, viewport: viewport, recommendation: { _ in nil })
        XCTAssertEqual(entries.map(\.messageId), [self.messageId(2), self.messageId(4)])
    }

    // A read's role is the row's layout; Added's posts, which came with no recommendation, read with no slate, rank 0.
    // Events keep `preview` (`newsFeedAttribution`).
    func testAReadsRoleIsItsLayout() {
        let viewport = CGRect(x: 0.0, y: 0.0, width: 390.0, height: 600.0)
        let recommendation = EngineFeedRecommendation(messageId: self.messageId(1), id: 99, rank: 2)
        let rows = [
            NewsReadMetricsRow(messageId: self.messageId(1), frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 100.0), layout: .cut),
            NewsReadMetricsRow(messageId: self.messageId(2), frame: CGRect(x: 0.0, y: 100.0, width: 390.0, height: 100.0), layout: .card)
        ]
        let entries = newsReadMetricsEntries(rows: rows, viewport: viewport, recommendation: { messageId in
            return messageId == recommendation.messageId ? recommendation : nil
        })
        XCTAssertEqual(entries[0].attribution, EngineFeedAttribution(recommendation: recommendation, role: .cut))
        XCTAssertEqual(entries[1].attribution, EngineFeedAttribution(recommendation: EngineFeedRecommendation(messageId: self.messageId(2), id: nil, rank: 0), role: .card))
        XCTAssertEqual(newsFeedAttribution(recommendation)?.role, .preview)
    }

    func testResolvingAnAlbumKeepsItsRecommendations() {
        let ids = [self.messageId(1), self.messageId(2)]
        let recommendations = [
            EngineFeedRecommendation(messageId: ids[0], id: 99, rank: 1),
            EngineFeedRecommendation(messageId: ids[1], id: 99, rank: 2)
        ]
        let entry = EngineFeedEntry(position: EngineFeedPosition(date: 1, peerId: self.channel, id: 2), messageIds: ids, groupingKey: 3, recommendations: recommendations)
        let resolved = newsResolvedEntries([entry], availableMessageIds: [ids[1]])
        XCTAssertEqual(resolved.first?.messageIds, [ids[1]])
        XCTAssertEqual(resolved.first?.recommendations, recommendations)
    }
    // The post card (a long press's preview): the whole post, read as `whole`, the card its viewport.
    func testACardReadIsWhole() {
        let entry = newsPreviewReadMetricsEntry(NewsPreviewRead(messageId: self.messageId(1), contentHeight: 900.0, cardHeight: 400.0, scrollOffset: 0.0), recommendation: nil)
        XCTAssertEqual(entry.messageId, self.messageId(1))
        XCTAssertEqual(entry.attribution?.role, .whole)
        XCTAssertEqual(entry.postHeightPx, 900.0)
        XCTAssertEqual(entry.viewportHeightPx, 400.0)
        XCTAssertEqual(entry.visibleTopPx, 0.0)
        XCTAssertEqual(entry.visibleBottomPx, 400.0)
    }

    func testTheVisibleRangeFollowsTheScroll() {
        func range(_ offset: CGFloat) -> (CGFloat, CGFloat) {
            let entry = newsPreviewReadMetricsEntry(NewsPreviewRead(messageId: self.messageId(1), contentHeight: 900.0, cardHeight: 400.0, scrollOffset: offset), recommendation: nil)
            return (entry.visibleTopPx, entry.visibleBottomPx)
        }
        XCTAssertTrue(range(300.0) == (300.0, 700.0))
        XCTAssertTrue(range(600.0) == (600.0, 900.0))
        // A bounce past the top shows less of the post.
        XCTAssertTrue(range(-20.0) == (0.0, 380.0))
    }

    func testAShortPostIsWhollyVisible() {
        let entry = newsPreviewReadMetricsEntry(NewsPreviewRead(messageId: self.messageId(1), contentHeight: 250.0, cardHeight: 250.0, scrollOffset: 0.0), recommendation: nil)
        XCTAssertEqual(entry.visibleTopPx, 0.0)
        XCTAssertEqual(entry.visibleBottomPx, 250.0)
        XCTAssertEqual(entry.postHeightPx, 250.0)
    }

    func testTheRecommendationIsCarried() {
        let recommendation = EngineFeedRecommendation(messageId: self.messageId(1), id: 7, rank: 3)
        let read = NewsPreviewRead(messageId: self.messageId(1), contentHeight: 900.0, cardHeight: 400.0, scrollOffset: 0.0)
        XCTAssertEqual(newsPreviewReadMetricsEntry(read, recommendation: recommendation).attribution, EngineFeedAttribution(recommendation: recommendation, role: .whole))
        XCTAssertEqual(newsPreviewReadMetricsEntry(read, recommendation: nil).attribution, EngineFeedAttribution(recommendation: EngineFeedRecommendation(messageId: self.messageId(1), id: nil, rank: 0), role: .whole))
    }
}
