import XCTest
import TelegramCore
@testable import NewsFeedSupport

final class NewsFeedAnalyticsTests: XCTestCase {
    private let channel = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(5))

    private func messageId(_ id: Int32) -> EngineMessage.Id {
        return EngineMessage.Id(peerId: self.channel, namespace: Namespaces.Message.Cloud, id: id)
    }

    // A row showing the whole post measures it; a preview (a compact card, a cut text) reports its full height as 0,
    // which the server reads as not measured.
    func testOnlyAWholePostIsMeasured() {
        let viewport = CGRect(x: 0.0, y: 100.0, width: 390.0, height: 600.0)
        let rows = [
            NewsReadMetricsRow(messageId: self.messageId(1), frame: CGRect(x: 0.0, y: 50.0, width: 390.0, height: 200.0), showsWholePost: true),
            NewsReadMetricsRow(messageId: self.messageId(2), frame: CGRect(x: 0.0, y: 250.0, width: 390.0, height: 120.0), showsWholePost: false)
        ]
        let entries = newsReadMetricsEntries(rows: rows, viewport: viewport, recommendation: { _ in nil })
        XCTAssertEqual(entries.map(\.messageId), [self.messageId(1), self.messageId(2)])
        // The first row's top 50 pt are under the header.
        XCTAssertEqual(entries[0].visibleTopPx, 50.0)
        XCTAssertEqual(entries[0].visibleBottomPx, 200.0)
        XCTAssertEqual(entries[0].postHeightPx, 200.0)
        XCTAssertEqual(entries[0].viewportHeightPx, 600.0)
        XCTAssertEqual(entries[1].postHeightPx, 0.0)
    }

    func testRowsOutsideTheViewportAreNotOnScreen() {
        let viewport = CGRect(x: 0.0, y: 100.0, width: 390.0, height: 600.0)
        let rows = [
            NewsReadMetricsRow(messageId: self.messageId(1), frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 100.0), showsWholePost: true),
            NewsReadMetricsRow(messageId: self.messageId(2), frame: CGRect(x: 0.0, y: 700.0, width: 390.0, height: 100.0), showsWholePost: true)
        ]
        XCTAssertTrue(newsReadMetricsEntries(rows: rows, viewport: viewport, recommendation: { _ in nil }).isEmpty)
    }

    // A recommended post is read as its `preview`; Added's posts, which came with none, carry no attribution.
    func testARecommendedPostIsReadAsItsPreview() {
        let viewport = CGRect(x: 0.0, y: 0.0, width: 390.0, height: 600.0)
        let recommendation = EngineFeedRecommendation(messageId: self.messageId(1), id: 99, rank: 2)
        let rows = [
            NewsReadMetricsRow(messageId: self.messageId(1), frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 100.0), showsWholePost: false),
            NewsReadMetricsRow(messageId: self.messageId(2), frame: CGRect(x: 0.0, y: 100.0, width: 390.0, height: 100.0), showsWholePost: false)
        ]
        let entries = newsReadMetricsEntries(rows: rows, viewport: viewport, recommendation: { messageId in
            return messageId == recommendation.messageId ? recommendation : nil
        })
        XCTAssertEqual(entries[0].attribution, EngineFeedAttribution(recommendation: recommendation, role: .preview))
        XCTAssertNil(entries[1].attribution)
        XCTAssertNil(newsFeedAttribution(nil))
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
}
