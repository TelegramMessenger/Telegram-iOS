import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

#if TELEGRAM_NEWS_FEED_API
final class FeedEventReporterTests: XCTestCase {
    private let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(77))

    // The reporter logs through `Logger.shared`, which traps until a logger is set: do not depend on another class's order.
    override func setUp() {
        super.setUp()
        Logger.setSharedLogger(ReadMetricsContractTests.logger)
    }

    private func event(_ id: Int64, messageId: Int32 = 12, action: EngineFeedAction = .openLink(.external), attribution: EngineFeedAttribution? = nil) -> PendingFeedEvent? {
        return PendingFeedEvent(peerId: self.peer, messageId: messageId, action: action, surface: .feed, attribution: attribution, durationMs: nil, eventTime: 1_800_000_000, randomId: id)
    }

    private func assertOutboxDrained(_ file: URL) {
        let deadline = Date().addingTimeInterval(1)
        while Date() < deadline {
            if let data = try? Data(contentsOf: file), let events = try? JSONDecoder().decode([PendingFeedEvent].self, from: data), events.isEmpty {
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTFail("Acknowledged events were not removed from disk")
    }

    func testValidatesIdsAndEncodesActionKinds() throws {
        XCTAssertNil(self.event(0))
        XCTAssertNil(self.event(1, messageId: 0))
        XCTAssertNil(self.event(1, messageId: -1, action: .openChannel))
        XCTAssertNotNil(self.event(1, messageId: 0, action: .hideChannel))
        XCTAssertNotNil(self.event(1, messageId: 0, action: .openChannel))

        let cases: [(EngineFeedAction, String, String?)] = [
            (.forward(.external), "forward", "external"),
            (.forward(.copyLink), "forward", "copy_link"),
            (.openLink(.external), "open_link", "external"),
            (.openLink(.inApp), "open_link", "in_app"),
            (.openMedia(.photo), "open_media", "photo"),
            (.openMedia(.video), "open_media", "video"),
            (.openMedia(.voice), "open_media", "voice"),
            (.openMedia(.round), "open_media", "round"),
            (.openMedia(.document), "open_media", "document"),
            (.openMedia(.gif), "open_media", "gif"),
            (.hideChannel, "hide_channel", nil),
            (.openChannel, "open_channel", nil),
            (.openPost, "open_post", nil),
            (.openInstantView, "open_iv", nil),
            (.expand, "expand", nil),
            (.listView, "list_view", nil)
        ]
        for (action, name, kind) in cases {
            let event = try XCTUnwrap(self.event(1, action: action))
            guard case let .inputFeedEvent(value) = event.apiEvent(peer: .inputPeerSelf) else {
                return XCTFail("Expected a feed event")
            }
            XCTAssertEqual(value.action, name)
            XCTAssertEqual(value.kind, kind)
            XCTAssertNil(value.recommendationRank)
            XCTAssertNil(value.recommendationId)
            XCTAssertNil(value.recommendationRole)
            XCTAssertEqual(value.randomId, 1)
        }

        let listView = try XCTUnwrap(PendingFeedEvent(peerId: self.peer, messageId: 12, action: .listView, surface: .chatList, attribution: nil, durationMs: 2_500, eventTime: 1_800_000_000, randomId: 2))
        guard case let .inputFeedEvent(value) = listView.apiEvent(peer: .inputPeerSelf) else {
            return XCTFail("Expected a feed event")
        }
        XCTAssertEqual(value.surface, "chat_list")
        XCTAssertEqual(value.durationMs, 2_500)

        let added = try XCTUnwrap(PendingFeedEvent(peerId: self.peer, messageId: 12, action: .openPost, surface: .added, attribution: nil, durationMs: nil, eventTime: 1_800_000_000, randomId: 3))
        guard case let .inputFeedEvent(addedValue) = added.apiEvent(peer: .inputPeerSelf) else {
            return XCTFail("Expected a feed event")
        }
        XCTAssertEqual(addedValue.surface, "added")
        XCTAssertNil(addedValue.recommendationId)
    }

    func testPreservesAttributionThroughPersistence() throws {
        let messageId = MessageId(peerId: self.peer, namespace: Namespaces.Message.Cloud, id: 12)
        let attribution = EngineFeedAttribution(recommendation: EngineFeedRecommendation(messageId: messageId, id: 500, rank: 7), role: .neighbour)
        let original = try XCTUnwrap(self.event(888, attribution: attribution))
        let restored = try JSONDecoder().decode(PendingFeedEvent.self, from: JSONEncoder().encode(original))
        guard case let .inputFeedEvent(value) = restored.apiEvent(peer: .inputPeerSelf) else { return XCTFail("Expected an event") }
        XCTAssertEqual(value.recommendationId, 500)
        XCTAssertEqual(value.recommendationRank, 7)
        XCTAssertEqual(value.recommendationRole, "neighbour")
        XCTAssertEqual(value.eventTime, 1_800_000_000)
        XCTAssertEqual(value.randomId, 888)
    }

    func testRetryUsesSameIdsAndSplitsAfterOneHundred() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("outbox.json")
        let originals = try (1...201).map { try XCTUnwrap(self.event(Int64($0))) }
        try JSONEncoder().encode(originals).write(to: file)
        let delivered = self.expectation(description: "all events delivered")
        let requests = Atomic<[[Int64]]>(value: [])
        let reporter = FeedEventReporter(file: file, batchDelay: 0, retryDelay: 0.01, send: { events in
            let ids = events.map(\.randomId)
            let batches = requests.modify { $0 + [ids] }
            if batches.count == 4 { delivered.fulfill() }
            return .single(batches.count == 1 ? .retry : .accepted)
        })
        wait(for: [delivered], timeout: 3)
        withExtendedLifetime(reporter) { self.assertOutboxDrained(file) }
        let batches = requests.with { $0 }
        XCTAssertEqual(batches, [(1...100).map(Int64.init), (1...100).map(Int64.init), (101...200).map(Int64.init), [201]])
        if ProcessInfo.processInfo.environment["NEWS_TELEMETRY_PROOF"] == "1" {
            print("NEWS_PROOF|Batched RPC attempts|\(batches.map(\.count)) with the same first 100 IDs on retry")
        }
    }

    func testRestartsWithUnacknowledgedEvents() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("outbox.json")
        let attempted = expectation(description: "attempted before restart")
        var reporter: FeedEventReporter? = FeedEventReporter(file: file, batchDelay: 0.01, send: { events in
            XCTAssertEqual(events.map(\.randomId), [1234])
            attempted.fulfill()
            return .single(.retry)
        })
        reporter?.enqueue(try XCTUnwrap(self.event(1234)))
        wait(for: [attempted], timeout: 3)
        reporter = nil
        let resumed = expectation(description: "resumed after restart")
        reporter = FeedEventReporter(file: file, send: { events in
            XCTAssertEqual(events.map(\.randomId), [1234])
            resumed.fulfill()
            return .single(.accepted)
        })
        wait(for: [resumed], timeout: 3)
        withExtendedLifetime(reporter) { self.assertOutboxDrained(file) }
        if ProcessInfo.processInfo.environment["NEWS_TELEMETRY_PROOF"] == "1" {
            print("NEWS_PROOF|Restart replay|random_id=1234 before and after reopening the outbox")
        }
    }

    func testIsolatesABadPeerWithoutDroppingGoodEvents() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("outbox.json")
        try JSONEncoder().encode([try XCTUnwrap(self.event(1)), try XCTUnwrap(self.event(2)), try XCTUnwrap(self.event(3))]).write(to: file)
        let valid = self.expectation(description: "valid events delivered")
        valid.expectedFulfillmentCount = 2
        let delivered = Atomic<[Int64]>(value: [])
        let reporter = FeedEventReporter(file: file, retryDelay: 0.01, send: { events in
            let ids = events.map(\.randomId)
            if ids.contains(2) { return .single(.refused) }
            _ = delivered.modify { $0 + ids }
            valid.fulfill()
            return .single(.accepted)
        })
        wait(for: [valid], timeout: 3)
        withExtendedLifetime(reporter) { self.assertOutboxDrained(file) }
        XCTAssertEqual(delivered.with { $0 }, [1, 3])
    }

    // A hold found past T ends at T, with T as its duration; one 30 days old (past Int32 in ms) is dropped, no trap.
    func testHoldEndsAtMaxAge() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("outbox.json")
        let now: Int32 = 1_800_000_000
        let held = { (id: Int64, age: Int32) in try XCTUnwrap(PendingFeedEvent(peerId: self.peer, messageId: 12, action: .openLink(.external), surface: .feed, attribution: nil, durationMs: nil, eventTime: now - age, randomId: id, held: true)) }
        let sent = self.expectation(description: "the hold at T sent")
        let reporter = FeedEventReporter(file: file, batchDelay: 0, clock: { now }, send: { events in
            XCTAssertEqual(events.map(\.randomId), [1])
            XCTAssertEqual(events.map(\.durationMs), [FeedEventReporter.maxAge * 1000])
            sent.fulfill()
            return .single(.accepted)
        })
        reporter.enqueue(try held(1, FeedEventReporter.maxAge + 1))
        reporter.enqueue(try held(2, 30 * 86_400))
        wait(for: [sent], timeout: 3)
        withExtendedLifetime(reporter) { self.assertOutboxDrained(file) }
    }
}
#endif
