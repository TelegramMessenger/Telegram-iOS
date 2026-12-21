import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

#if TELEGRAM_NEWS_FEED_API
private final class DelayedNewsServer {
    private let queue = Queue(name: "DelayedNewsServer")
    private let start = DispatchTime.now().uptimeNanoseconds

    enum Reply {
        case payload(Buffer, String)
        case error(MTRpcError, String)
        case lost(() -> Void)
    }

    static func bool(_ value: Bool) -> Reply {
        let buffer = Buffer()
        buffer.appendInt32(value ? Int32(bitPattern: 0x997275b5) : Int32(bitPattern: 0xbc799737))
        return .payload(buffer, value ? "Bool.true" : "Bool.false")
    }

    func trace(_ detail: String) {
        guard ProcessInfo.processInfo.environment["NEWS_TELEMETRY_PROOF"] == "1" else { return }
        let elapsed = (DispatchTime.now().uptimeNanoseconds - self.start) / 1_000_000
        print("NEWS_MOCK|\(elapsed)|\(detail)")
    }

    func respond<T>(_ rpc: NewsRPC<T>, after seconds: Double, with reply: Reply) -> Signal<T, MTRpcError> {
        return (Signal<Void, MTRpcError>.single(()) |> delay(seconds, queue: self.queue))
        |> mapToSignal { _ -> Signal<T, MTRpcError> in
            switch reply {
            case let .payload(data, label):
                self.trace("← \(rpc.0.name) · \(label)")
                guard let value = rpc.2.parse(data) else {
                    XCTFail("The production response decoder rejected the mock payload")
                    return .fail(MTRpcError(errorCode: 500, errorDescription: "MOCK_PAYLOAD_INVALID"))
                }
                return .single(value)
            case let .error(error, label):
                self.trace("← \(rpc.0.name) · \(label)")
                return .fail(error)
            case let .lost(onDrop):
                self.trace("← \(rpc.0.name) · acknowledgment lost")
                onDrop()
                return .never()
            }
        }
    }
}

final class NewsTelemetryMockServerTests: XCTestCase {

    // The reporter logs through `Logger.shared`, which traps until a logger is set: do not depend on another class's order.
    override func setUp() {
        super.setUp()
        Logger.setSharedLogger(ReadMetricsContractTests.logger)
    }
    private let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(77))
    private let inputPeer = Api.InputPeer.inputPeerChannel(.init(channelId: 77, accessHash: 1))

    func testEveryClientActionAndSurfaceReachesTheWire() throws {
        let server = DelayedNewsServer()
        let delivered = expectation(description: "all action variants acknowledged")
        let scenarios: [(EngineFeedAction, EngineFeedSurface, EngineFeedRecommendationRole?, Int32, String, String?)] = [
            (.openPost, .feed, .preview, 12, "open_post", nil),
            (.openChannel, .feed, .preview, 12, "open_channel", nil),
            (.hideChannel, .feed, .preview, 12, "hide_channel", nil),
            (.forward(.external), .feed, .preview, 12, "forward", "external"),
            (.forward(.copyLink), .search, .preview, 12, "forward", "copy_link"),
            (.openLink(.external), .channel, .opened, 12, "open_link", "external"),
            (.openLink(.inApp), .channel, .neighbour, 13, "open_link", "in_app"),
            (.openInstantView, .channel, .opened, 12, "open_iv", nil),
            (.openMedia(.photo), .feed, .preview, 12, "open_media", "photo"),
            (.openMedia(.video), .discussion, nil, 13, "open_media", "video"),
            (.openMedia(.voice), .channel, .opened, 12, "open_media", "voice"),
            (.openMedia(.round), .channel, .neighbour, 13, "open_media", "round"),
            (.openMedia(.document), .chat, nil, 12, "open_media", "document"),
            (.openMedia(.gif), .saved, nil, 12, "open_media", "gif"),
            (.openChannel, .channelRecommendation, nil, 0, "open_channel", nil),
            (.openPost, .story, nil, 12, "open_post", nil)
        ]
        let recommendation = EngineFeedRecommendation(
            messageId: MessageId(peerId: self.peer, namespace: Namespaces.Message.Cloud, id: 12),
            id: 551, rank: 2
        )
        let events = try scenarios.enumerated().map { offset, scenario in
            let attribution = scenario.2.map { EngineFeedAttribution(recommendation: recommendation, role: $0) }
            return try XCTUnwrap(PendingFeedEvent(
                peerId: self.peer, messageId: scenario.3, action: scenario.0, surface: scenario.1,
                attribution: attribution, durationMs: offset == 5 ? 1_250 : nil,
                eventTime: 1_800_000_000, randomId: Int64(offset + 1)
            ))
        }
        let request = requestFeedEvents(events.map { $0.apiEvent(peer: self.inputPeer) }, request: { rpc in
            let decoded = self.decodeEvents(rpc)
            XCTAssertEqual(decoded.count, scenarios.count)
            for (offset, pair) in zip(decoded, scenarios).enumerated() {
                let (event, scenario) = pair
                XCTAssertEqual(event.action, scenario.4)
                XCTAssertEqual(event.kind, scenario.5)
                XCTAssertEqual(event.surface, scenario.1.rawValue)
                XCTAssertEqual(event.msgId, scenario.3)
                XCTAssertEqual(event.recommendationRole, scenario.2?.rawValue)
                XCTAssertEqual(event.recommendationId, scenario.2 == nil ? nil : 551)
                XCTAssertEqual(event.recommendationRank, scenario.2 == nil ? nil : 2)
                XCTAssertEqual(event.eventTime, 1_800_000_000)
                XCTAssertEqual(event.durationMs, offset == 5 ? 1_250 : nil)
                XCTAssertEqual(event.randomId, Int64(offset + 1))
                guard case let .inputPeerChannel(peer) = event.peer else {
                    XCTFail("Expected the original channel peer")
                    continue
                }
                XCTAssertEqual(peer.channelId, 77)
            }
            return server.respond(rpc, after: 0.10, with: DelayedNewsServer.bool(true))
        }).start(next: { result in
            guard case .accepted = result else { return XCTFail("Expected acknowledgment") }
            delivered.fulfill()
        })
        defer { request.dispose() }
        wait(for: [delivered], timeout: 3)
    }

    func testDislikeRetainsItsSeparateRPC() {
        let server = DelayedNewsServer()
        let delivered = expectation(description: "feed.dislikePost acknowledged")
        let request = requestFeedPostVote(peer: self.inputPeer, messageId: 12, like: false, request: { rpc in
            let reader = BufferReader(rpc.1)
            XCTAssertEqual(reader.readInt32(), 0x4d70175c)
            let peer = reader.readInt32().flatMap { Api.parse(reader, signature: $0) as? Api.InputPeer }
            guard case let .inputPeerChannel(channel)? = peer else {
                XCTFail("Expected a channel peer")
                return .fail(MTRpcError(errorCode: 400, errorDescription: "TEST_WRONG_PEER"))
            }
            XCTAssertEqual(channel.channelId, 77)
            XCTAssertEqual(reader.readInt32(), 12)
            return server.respond(rpc, after: 0.10, with: DelayedNewsServer.bool(true))
        }).start(next: { result in
            guard case .boolTrue = result else { return XCTFail("Expected acknowledgment") }
            delivered.fulfill()
        })
        defer { request.dispose() }
        wait(for: [delivered], timeout: 3)
    }

    func testLinkCompletionReportsOnceAfterSuccessfulOpen() throws {
        for kind in [EngineFeedLinkKind.external, .inApp] {
            var reports: [Api.InputFeedEvent] = []
            let complete = EngineFeedAction.openLink(kind).reportOnSuccess { action in
                if let event = PendingFeedEvent(peerId: self.peer, messageId: 12, action: action, surface: .feed, attribution: nil, durationMs: nil, eventTime: 1, randomId: 1) {
                    reports.append(event.apiEvent(peer: self.inputPeer))
                }
            }
            complete(false)
            XCTAssertTrue(reports.isEmpty)
            complete(true)
            complete(true)
            XCTAssertEqual(reports.count, 1)
            guard case let .inputFeedEvent(event) = try XCTUnwrap(reports.first) else {
                return XCTFail("Expected a link event")
            }
            XCTAssertEqual(event.action, "open_link")
            XCTAssertEqual(event.kind, kind.rawValue)
        }
    }

    func testForYouRequestCarriesRefreshOnlyForARefresh() {
        let cases: [(query: String?, refresh: Bool, flags: Int32)] = [(nil, false, 0), (nil, true, 1 << 1), ("cats", false, 1 << 0)]
        for (query, refresh, flags) in cases {
            var sent: (constructor: Int32?, flags: Int32?)?
            let _ = requestForYouBatch(query: query, limit: 40, refresh: refresh, request: { rpc in
                let reader = BufferReader(rpc.1)
                sent = (reader.readInt32(), reader.readInt32())
                return .complete()
            }, store: { _ in .single([]) }, onError: { _ in }).start()
            XCTAssertEqual(sent?.constructor, 0x33b8e5eb)
            XCTAssertEqual(sent?.flags, flags, "query \(query ?? "none"), refresh \(refresh)")
        }
    }

    func testDelayedFeedPagesAndPreviewReadUseRealRPCPayloads() throws {
        let server = DelayedNewsServer()
        let read = expectation(description: "preview read acknowledged")
        let tracker = MessageReadMetricsTracker(surface: .feed)
        let upload = MetaDisposable()
        defer { upload.dispose() }

        let initial = self.feedReply(id: 551, items: [
            .feedItemMessageGroup(.init(messages: [self.message(9), self.message(5), self.message(4)])),
            .feedItemInterestCategories,
            .feedItemMessage(.init(message: self.message(7)))
        ])
        let next = self.feedReply(id: 552, items: [.feedItemMessage(.init(message: self.message(8)))])
        let firstPage = try XCTUnwrap(self.fetch(server: server, after: 0.25, reply: initial))
        let nextPage = try XCTUnwrap(self.fetch(server: server, after: 0.10, reply: next))
        XCTAssertNil(self.fetch(server: server, after: 0.12, reply: .error(MTRpcError(errorCode: 503, errorDescription: "SERVICE_UNAVAILABLE"), "503 SERVICE_UNAVAILABLE")))

        let combined = appendingForYouBatch(firstPage, nextPage)
        let recommendations = combined.flatMap { item -> [EngineFeedRecommendation] in
            guard case let .post(entry) = item else { return [] }
            return entry.recommendations ?? []
        }
        let byId = Dictionary(uniqueKeysWithValues: recommendations.map { ($0.messageId.id, $0) })
        // An album is one item of the answer's ranks: 5 and 4 share rank 1, 7 is 2; 8 is the second answer's first.
        XCTAssertEqual(byId.mapValues(\.rank), [5: 1, 4: 1, 7: 2, 8: 1])
        XCTAssertEqual(byId.mapValues(\.id), [5: 551, 4: 551, 7: 551, 8: 552])
        XCTAssertNil(byId[9])
        let recommendation = try XCTUnwrap(byId[5])
        server.trace("Ranked stored posts · " + byId.keys.sorted().compactMap { id in
            byId[id].map { "\(id)=\($0.id ?? 0)/\($0.rank)" }
        }.joined(separator: ", ") + " (response/rank)")

        let tracking = tracker.completedMetrics.start(next: { metric in
            upload.set(requestPeerReadMetrics(peer: self.inputPeer, metrics: [metric], request: { rpc in
                let reader = BufferReader(rpc.1)
                XCTAssertEqual(reader.readInt32(), 0x4067c5e6)
                let peer = reader.readInt32().flatMap { Api.parse(reader, signature: $0) as? Api.InputPeer }
                guard case let .inputPeerChannel(channel)? = peer else {
                    XCTFail("Expected a channel peer")
                    return .fail(MTRpcError(errorCode: 500, errorDescription: "MOCK_REQUEST_INVALID"))
                }
                XCTAssertEqual(channel.channelId, 77)
                XCTAssertEqual(reader.readInt32(), 0x1cb5c415)
                let metrics = Api.parseVector(reader, elementSignature: 0, elementType: Api.InputMessageReadMetric.self)
                XCTAssertEqual(metrics?.count, 1)
                guard case let .inputMessageReadMetric(decoded)? = metrics?.first else {
                    XCTFail("Missing read metric on the wire")
                    return .fail(MTRpcError(errorCode: 500, errorDescription: "MOCK_REQUEST_INVALID"))
                }
                XCTAssertEqual(decoded.msgId, 5)
                XCTAssertEqual(decoded.recommendationId, 551)
                XCTAssertEqual(decoded.recommendationRank, 1)
                XCTAssertEqual(decoded.recommendationRole, "preview")
                XCTAssertEqual(decoded.surface, "feed")
                XCTAssertEqual(decoded.heightToViewportRatioPermille, 2000)
                XCTAssertEqual(decoded.seenRangeRatioPermille, 250)
                XCTAssertGreaterThanOrEqual(decoded.timeInViewMs, 300)
                XCTAssertNotNil(decoded.eventTime)
                server.trace("→ \(rpc.0.name) · post \(decoded.msgId), \(decoded.recommendationId ?? 0)/\(decoded.recommendationRank ?? 0), \(decoded.recommendationRole ?? "?"), ratios \(decoded.heightToViewportRatioPermille)/\(decoded.seenRangeRatioPermille)‰")
                return server.respond(rpc, after: 0.15, with: DelayedNewsServer.bool(true))
            }).start(completed: { read.fulfill() }))
        })
        defer { tracking.dispose() }
        tracker.updateVisibleMessages([.init(
            messageId: recommendation.messageId, visibleTopPx: 0, visibleBottomPx: 250, postHeightPx: 1000, viewportHeightPx: 500,
            attribution: .init(recommendation: recommendation, role: .preview)
        )])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { tracker.finalizeAll() }
        wait(for: [read], timeout: 4)
    }

    func testDelayedFalseAndTransientErrorRetainBytesAndSerializeBatches() throws {
        let server = DelayedNewsServer()
        let file = try self.outboxFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let originals = try (1...100).map { try self.event(Int64($0)) }
        try JSONEncoder().encode(originals).write(to: file)
        let firstSent = expectation(description: "initial request in flight")
        let lastSent = expectation(description: "follow-up request")
        let allowFirstReply = ValuePromise(false)
        let packets = Atomic<[Data]>(value: [])
        let reporter = FeedEventReporter(file: file, batchDelay: 0.05, retryDelay: 0.10, send: { events in
            requestFeedEvents(events.map { $0.apiEvent(peer: self.inputPeer) }, request: { rpc in
                let attempt = packets.modify { $0 + [rpc.1.makeData()] }.count
                let ids = self.eventIds(rpc)
                server.trace("→ attempt \(attempt) · \(ids.count) events · IDs \(ids.first ?? 0)…\(ids.last ?? 0)")
                switch attempt {
                case 1:
                    XCTAssertEqual(ids, (1...100).map(Int64.init))
                    firstSent.fulfill()
                    return allowFirstReply.get()
                    |> filter { $0 }
                    |> take(1)
                    |> castError(MTRpcError.self)
                    |> mapToSignal { _ in server.respond(rpc, after: 0.25, with: DelayedNewsServer.bool(false)) }
                case 2:
                    return server.respond(rpc, after: 0.12, with: .error(MTRpcError(errorCode: 503, errorDescription: "SERVICE_UNAVAILABLE"), "503 SERVICE_UNAVAILABLE"))
                case 3:
                    return server.respond(rpc, after: 0.15, with: DelayedNewsServer.bool(true))
                case 4:
                    XCTAssertEqual(ids, [101])
                    lastSent.fulfill()
                    return server.respond(rpc, after: 0.10, with: DelayedNewsServer.bool(true))
                default:
                    XCTFail("Unexpected request \(attempt)")
                    return .never()
                }
            })
        })
        wait(for: [firstSent], timeout: 3)
        reporter.enqueue(try self.event(101))
        self.assertOutbox(file, ids: (1...101).map(Int64.init))
        XCTAssertEqual(packets.with { $0.count }, 1)
        server.trace("Outbox holds 101 IDs while first request is in flight")
        allowFirstReply.set(true)
        wait(for: [lastSent], timeout: 5)
        withExtendedLifetime(reporter) { self.assertOutbox(file, ids: []) }
        let sent = packets.with { $0 }
        XCTAssertEqual(sent.count, 4)
        XCTAssertEqual(Set(sent.prefix(3)).count, 1)
        server.trace("First three request bodies identical · outbox drained")
    }

    // A bad peer is a refusal (reads.md §5): the batch is halved down to the one event, dropped after 3.
    func testDelayedInvalidPeerReplyIsolatesOnlyBadEvent() throws {
        let server = DelayedNewsServer()
        let file = try self.outboxFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try JSONEncoder().encode([self.event(1), self.event(2), self.event(3)]).write(to: file)
        let delivered = Atomic<[Int64]>(value: [])
        let attempts = Atomic<[[Int64]]>(value: [])
        let reporter = FeedEventReporter(file: file, retryDelay: 0.05, send: { events in
            requestFeedEvents(events.map { event in
                let peer = event.randomId == 2 ? Api.InputPeer.inputPeerChannel(.init(channelId: 999, accessHash: 0)) : self.inputPeer
                return event.apiEvent(peer: peer)
            }, request: { rpc in
                let decoded = self.decodeEvents(rpc)
                let ids = decoded.compactMap(\.randomId)
                _ = attempts.modify { $0 + [ids] }
                let badPeer = decoded.contains { event in
                    if case let .inputPeerChannel(channel) = event.peer { return channel.channelId == 999 }
                    return false
                }
                server.trace("→ peer isolation · IDs \(ids)")
                if badPeer {
                    return server.respond(rpc, after: 0.06, with: .error(MTRpcError(errorCode: 400, errorDescription: "PEER_ID_INVALID"), "400 PEER_ID_INVALID"))
                }
                _ = delivered.modify { $0 + ids }
                return server.respond(rpc, after: 0.06, with: DelayedNewsServer.bool(true))
            })
        })
        withExtendedLifetime(reporter) { self.assertOutbox(file, ids: [], timeout: 4) }
        // The order is kept: 2 refused alone three times is dropped before 3 is sent.
        XCTAssertEqual(attempts.with { $0 }, [[1, 2, 3], [1], [2, 3], [2], [2], [2], [3]])
        XCTAssertEqual(delivered.with { $0 }, [1, 3])
        server.trace("Peer 999 isolated · valid IDs delivered: \(delivered.with { $0 })")
    }

    func testLostAcknowledgmentReplaysSameIdAfterReporterRestart() throws {
        let server = DelayedNewsServer()
        let file = try self.outboxFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let lost = expectation(description: "mock server dropped the first acknowledgment")
        let applied = Atomic<Set<Int64>>(value: [])
        let packets = Atomic<[Data]>(value: [])
        func makeReporter() -> FeedEventReporter {
            return FeedEventReporter(file: file, batchDelay: 0.04, send: { events in
                requestFeedEvents(events.map { $0.apiEvent(peer: self.inputPeer) }, request: { rpc in
                    let ids = self.eventIds(rpc)
                    XCTAssertEqual(ids, [1234])
                    let attempt = packets.modify { $0 + [rpc.1.makeData()] }.count
                    let stored = applied.modify { $0.union(ids) }
                    server.trace("→ restart test · attempt \(attempt) · ID \(ids.first ?? 0) · server unique count \(stored.count)")
                    if attempt == 1 {
                        return server.respond(rpc, after: 0.10, with: .lost { lost.fulfill() })
                    }
                    return server.respond(rpc, after: 0.15, with: DelayedNewsServer.bool(true))
                })
            })
        }
        var reporter: FeedEventReporter? = makeReporter()
        weak var original = reporter
        reporter?.enqueue(try self.event(1234))
        wait(for: [lost], timeout: 3)
        self.assertOutbox(file, ids: [1234])
        reporter = nil
        self.waitUntil(timeout: 2) { original == nil }
        server.trace("Reporter recreated from the same outbox")
        reporter = makeReporter()
        withExtendedLifetime(reporter) { self.assertOutbox(file, ids: []) }
        XCTAssertEqual(packets.with { $0.count }, 2)
        XCTAssertEqual(Set(packets.with { $0 }).count, 1)
        XCTAssertEqual(applied.with { $0 }, [1234])
        server.trace("Replay bytes identical · mock server applied ID 1234 once")
    }

    private func message(_ id: Int32) -> Api.Message {
        return .messageEmpty(.init(flags: 1, id: id, peerId: .peerChannel(.init(channelId: 77))))
    }

    private func feedReply(id: Int64, items: [Api.FeedItem]) -> DelayedNewsServer.Reply {
        let payload = Buffer()
        Api.serializeObject(Api.feed.ForYouFeed.forYouFeed(.init(flags: 1, items: items, chats: [], users: [], recommendationId: id)), buffer: payload, boxed: true)
        return .payload(payload, "response \(id) · \(items.count) feed items")
    }

    private func fetch(server: DelayedNewsServer, after seconds: Double, reply: DelayedNewsServer.Reply) -> [EngineForYouItem]? {
        let complete = expectation(description: "For You fetch delivered")
        var result: [EngineForYouItem]?
        let handledError = Atomic(value: false)
        let disposable = requestForYouBatch(query: nil, limit: 50, refresh: false, request: { rpc in
            let reader = BufferReader(rpc.1)
            XCTAssertEqual(reader.readInt32(), 0x33b8e5eb)
            XCTAssertEqual(reader.readInt32(), 0)
            XCTAssertEqual(reader.readInt32(), 50)
            server.trace("→ \(rpc.0.name) · limit 50")
            return server.respond(rpc, after: seconds, with: reply)
        }, store: { parsed in
            let stored = parsed.elements.flatMap { element -> [Api.Message] in
                switch element {
                case let .message(message): return [message]
                case let .messageGroup(group): return group
                case .interests: return []
                }
            }.compactMap { message -> FeedPageMessage? in
                guard let id = message.id(), id.id != 9 else { return nil }
                return FeedPageMessage(id: id, timestamp: 100, groupingKey: id.id == 7 ? nil : 22)
            }
            return .single(stored)
        }, onError: { error in
            XCTAssertEqual(error.errorDescription, "SERVICE_UNAVAILABLE")
            _ = handledError.swap(true)
        })
        |> deliverOnMainQueue
        let subscription = disposable.start(next: { value in
            result = value
        }, completed: { complete.fulfill() })
        defer { subscription.dispose() }
        wait(for: [complete], timeout: 3)
        if case .error = reply { XCTAssertTrue(handledError.with { $0 }) }
        return result
    }

    private func event(_ id: Int64) throws -> PendingFeedEvent {
        let message = MessageId(peerId: self.peer, namespace: Namespaces.Message.Cloud, id: 5)
        let attribution = EngineFeedAttribution(recommendation: .init(messageId: message, id: 551, rank: 2), role: .preview)
        return try XCTUnwrap(PendingFeedEvent(peerId: self.peer, messageId: message.id, action: .openLink(.external), surface: .feed, attribution: attribution, durationMs: nil, eventTime: 1_800_000_000, randomId: id))
    }

    private func decodeEvents(_ rpc: NewsRPC<Api.Bool>) -> [Api.InputFeedEvent.Cons_inputFeedEvent] {
        let reader = BufferReader(rpc.1)
        XCTAssertEqual(reader.readInt32(), Int32(bitPattern: 0xe4a2d5d0))
        XCTAssertEqual(reader.readInt32(), 0x1cb5c415)
        guard let events = Api.parseVector(reader, elementSignature: 0, elementType: Api.InputFeedEvent.self) else {
            XCTFail("The mock server could not decode the action request")
            return []
        }
        XCTAssertLessThanOrEqual(events.count, 100)
        return events.map { event in
            switch event {
            case let .inputFeedEvent(data): return data
            }
        }
    }

    private func eventIds(_ rpc: NewsRPC<Api.Bool>) -> [Int64] {
        return self.decodeEvents(rpc).compactMap { event in
            XCTAssertEqual(event.action, "open_link")
            XCTAssertEqual(event.kind, "external")
            XCTAssertEqual(event.recommendationId, 551)
            XCTAssertEqual(event.recommendationRank, 2)
            XCTAssertEqual(event.recommendationRole, "preview")
            XCTAssertEqual(event.eventTime, 1_800_000_000)
            XCTAssertEqual(event.surface, "feed")
            return event.randomId
        }
    }

    private func outboxFile() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("outbox.json")
    }

    private func assertOutbox(_ file: URL, ids: [Int64], timeout: TimeInterval = 2) {
        self.waitUntil(timeout: timeout) {
            guard let data = try? Data(contentsOf: file), let events = try? JSONDecoder().decode([PendingFeedEvent].self, from: data) else { return false }
            return events.map(\.randomId) == ids
        }
    }

    private func waitUntil(timeout: TimeInterval, condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(condition(), "Timed out waiting for the expected mock state")
    }
}
#endif
