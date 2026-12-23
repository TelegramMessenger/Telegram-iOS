import Foundation
import Postbox
import XCTest
@testable import TelegramCore

// reads.md N29: a channel row with an unread post, whole on screen while the list stands still at least 2 s, reports
// one list_view, duration = the standstill, event_time = its start; once per (channel, post) per app session.
final class ChatListViewTrackerTests: XCTestCase {
    private func messageId(_ channel: Int64, _ id: Int32) -> EngineMessage.Id {
        return EngineMessage.Id(peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(channel)), namespace: Namespaces.Message.Cloud, id: id)
    }

    func testAStandstillOfTwoSecondsReportsEachRowOnce() {
        var reports: [(EngineMessage.Id, Int32)] = []
        let tracker = ChatListViewTracker(accountId: 1, report: { messageId, durationMs, _ in reports.append((messageId, durationMs)) })
        let a = self.messageId(9_001, 10), b = self.messageId(9_002, 20)
        tracker.update(rows: [a, b], now: 0.0)
        tracker.update(rows: nil, now: 3.0)
        XCTAssertEqual(Set(reports.map(\.0)), [a, b])
        XCTAssertEqual(reports.map(\.1), [3_000, 3_000])

        // The same posts seen again in this app session: nothing.
        tracker.update(rows: [a, b], now: 10.0)
        tracker.update(rows: nil, now: 15.0)
        XCTAssertEqual(reports.count, 2)
    }

    func testAShortStandstillReportsNothing() {
        var reports: [EngineMessage.Id] = []
        let tracker = ChatListViewTracker(accountId: 1, report: { messageId, _, _ in reports.append(messageId) })
        let a = self.messageId(9_003, 10)
        tracker.update(rows: [a], now: 0.0)
        tracker.update(rows: nil, now: 1.0)
        XCTAssertTrue(reports.isEmpty)
        // An unchanged set keeps its standstill; a new post of the channel is a new row.
        tracker.update(rows: [a], now: 2.0)
        tracker.update(rows: [a], now: 3.0)
        tracker.update(rows: [self.messageId(9_003, 11)], now: 4.5)
        XCTAssertEqual(reports, [a])
    }
}
