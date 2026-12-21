import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

/// The read-metrics contract, one test per rule the audit of 2026-11-10 found broken in `MessageReadMetricsTracker`
/// and `FeedEventReporter`. A test asserts what the contract says, so it fails while its defect is there; each prints
/// what it measured as an `RM_CHECK|<id>|…` line. Real timers: the cap test alone takes seven minutes.
final class ReadMetricsContractTests: XCTestCase {
    private let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(77))

    // The reporter logs through `Logger.shared`, which traps until a logger is set.
    static let logger: Logger = {
        let path = NSTemporaryDirectory() + "read-metrics-contract-tests-\(getpid())"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        return logger
    }()

    // Reads none of the sync or index switches, so its eight minutes of real timers run on TelegramCoreTests only.
    override func setUpWithError() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["TELEGRAM_CORE_TESTS_VARIANT"] == "1", "runs on TelegramCoreTests only")
        try super.setUpWithError()
    }

    override func setUp() {
        super.setUp()
        Logger.setSharedLogger(ReadMetricsContractTests.logger)
    }

    private func entry(height: CGFloat = 400, bottom: CGFloat = 400, viewport: CGFloat = 800) -> MessageReadMetricsTracker.VisibleMessageEntry {
        let message = MessageId(peerId: self.peer, namespace: Namespaces.Message.Cloud, id: 1)
        return .init(messageId: message, visibleTopPx: 0, visibleBottomPx: bottom, postHeightPx: height, viewportHeightPx: viewport)
    }

    /// Runs each step on the main queue at its offset in seconds, and returns `end` seconds after the start.
    private func run(_ steps: [(Double, () -> Void)], until end: Double) {
        let done = expectation(description: "the timeline ran")
        for (at, step) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + at, execute: step)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + end) {
            done.fulfill()
        }
        wait(for: [done], timeout: end + 30)
    }

    private func describe(_ metrics: [TelegramMessageReadMetric]) -> String {
        return metrics.map { "\($0.timeInViewMs)/\($0.activeTimeInViewMs)ms \(Int(($0.heightToViewportRatio * 1000).rounded()))/\(Int(($0.seenRangeRatio * 1000).rounded()))permille" }.joined(separator: ", ")
    }

    // R9. A phase ends only after 300 ms fully out of view: a post that leaves for 100 ms at a time is one read.
    func testR9APostTremblingAtTheEdgeIsOneRead() {
        let tracker = MessageReadMetricsTracker(surface: .channel)
        var metrics: [TelegramMessageReadMetric] = []
        let subscription = tracker.completedMetrics.start(next: { metrics.append($0) })
        var steps: [(Double, () -> Void)] = []
        for i in 0 ..< 10 {
            steps.append((Double(i) * 0.3, { tracker.updateVisibleMessages([self.entry()]) }))
            steps.append((Double(i) * 0.3 + 0.2, { tracker.updateVisibleMessages([]) }))
        }
        self.run(steps, until: 4.0)
        metrics += tracker.endAllPhases()
        subscription.dispose()
        print("RM_CHECK|R9|on screen 10 x 0.2 s with 0.1 s gaps|metrics=\(metrics.count) [\(self.describe(metrics))]")
        XCTAssertEqual(metrics.count, 1, "2 s on screen, never 300 ms out of view: one read")
        XCTAssertGreaterThanOrEqual(metrics.first?.timeInViewMs ?? 0, 1_500)
    }

    // R10 / P1. A layout change ends the read: the whole post read 2 s keeps its own geometry, and the card it
    // collapsed to is a read of its own (dropped here, being under the minimum time).
    func testR10ALayoutChangeEndsTheRead() {
        let tracker = MessageReadMetricsTracker(surface: .feed)
        var metrics: [TelegramMessageReadMetric] = []
        let subscription = tracker.completedMetrics.start(next: { metrics.append($0) })
        let recommendation = EngineFeedRecommendation(messageId: MessageId(peerId: self.peer, namespace: Namespaces.Message.Cloud, id: 1), id: nil, rank: 0)
        func entry(height: CGFloat, role: EngineFeedRecommendationRole) -> MessageReadMetricsTracker.VisibleMessageEntry {
            return .init(messageId: recommendation.messageId, visibleTopPx: 0, visibleBottomPx: min(height, 800), postHeightPx: height, viewportHeightPx: 800, attribution: EngineFeedAttribution(recommendation: recommendation, role: role))
        }
        self.run([
            (0.0, { tracker.updateVisibleMessages([entry(height: 1_200, role: .whole)]) }),
            (2.0, { tracker.updateVisibleMessages([entry(height: 300, role: .card)]) }),
            (2.1, { tracker.updateVisibleMessages([]) })
        ], until: 3.0)
        metrics += tracker.endAllPhases()
        subscription.dispose()
        print("RM_CHECK|R10|whole post 1200 px read 2 s, then a card for 0.1 s|[\(self.describe(metrics))]")
        XCTAssertEqual(metrics.count, 1)
        XCTAssertEqual(metrics.first?.heightToViewportRatio ?? 0, 1.5, accuracy: 0.001)
        XCTAssertEqual(metrics.first?.attribution?.role, .whole)
    }

    // R4, the tracker's half: time on an active screen counts from the moment the screen is active again. The chat
    // sets the tracker active and calls no update (`ChatHistoryListNode.swift`, the `canReadHistory` subscriber).
    func testR4APhaseCountsAgainOnceTheScreenIsActive() {
        let tracker = MessageReadMetricsTracker(surface: .channel)
        var metrics: [TelegramMessageReadMetric] = []
        let subscription = tracker.completedMetrics.start(next: { metrics.append($0) })
        self.run([
            (0.0, { tracker.updateVisibleMessages([self.entry()]) }),
            (1.0, { tracker.setIsActive(false) }),
            (1.5, { tracker.setIsActive(true) }),
            (4.5, { tracker.updateVisibleMessages([self.entry()]) }),
            (5.0, { tracker.updateVisibleMessages([]) })
        ], until: 6.0)
        metrics += tracker.endAllPhases()
        subscription.dispose()
        let total = metrics.reduce(0) { $0 + $1.timeInViewMs }
        print("RM_CHECK|R4|on an active screen 1.0 + 3.5 s|in_view=\(total) ms [\(self.describe(metrics))]")
        XCTAssertGreaterThanOrEqual(total, 4_000, "1.0 s before the pause and 3.5 s after it")
    }

    // R2. A read is ended and handed over when the app leaves, with the time it happened.
    func testR2AReadIsEndedWhenTheAppLeaves() {
        let tracker = MessageReadMetricsTracker(surface: .channel)
        var metrics: [TelegramMessageReadMetric] = []
        var deliveredWhileAway = 0
        let subscription = tracker.completedMetrics.start(next: { metrics.append($0) })
        let start = Int32(Date().timeIntervalSince1970)
        self.run([
            (0.0, { tracker.updateVisibleMessages([self.entry()]) }),
            (1.0, { tracker.setIsActive(false) }),
            (6.0, { deliveredWhileAway = metrics.count }),
            (6.0, { tracker.setIsActive(true); tracker.updateVisibleMessages([]) })
        ], until: 7.0)
        subscription.dispose()
        let lateness = metrics.first?.eventTime.map { $0 - start - 1 }
        print("RM_CHECK|R2|read 1 s, away 5 s|delivered while away=\(deliveredWhileAway) event_time is \(lateness.map(String.init) ?? "-") s after the read [\(self.describe(metrics))]")
        XCTAssertEqual(deliveredWhileAway, 1, "the read is handed over when the app leaves, not when it returns")
        XCTAssertLessThanOrEqual(lateness ?? 99, 1, "event_time is when the post was read")
    }

    // R5 under P8 (decided 2026-11-14). At the cap a read goes on at once if the user is active (input in the last
    // 15 s); else it is parked: one row, nothing more until the next input, which starts a new read.
    func testR5AnIdleScreenSendsOneRowPerPostAndAReadWithInputGoesOn() {
        // idle; input at 400 s; input every 10 s; input at 100 s only
        let trackers = (0 ..< 4).map { _ in MessageReadMetricsTracker(surface: .feed) }
        var metrics: [[TelegramMessageReadMetric]] = [[], [], [], []]
        let subscriptions = trackers.indices.map { i in trackers[i].completedMetrics.start(next: { metrics[i].append($0) }) }
        var steps: [(Double, () -> Void)] = [(0.0, { trackers.forEach { $0.updateVisibleMessages([self.entry()]) } }), (400.0, { trackers[1].reportUserActivity() }), (100.0, { trackers[3].reportUserActivity() })]
        steps += stride(from: 10.0, through: 420.0, by: 10.0).map { at in (at, { trackers[2].reportUserActivity() }) }
        self.run(steps, until: 430.0)
        for i in trackers.indices {
            metrics[i] += trackers[i].endAllPhases()
        }
        subscriptions.forEach { $0.dispose() }
        print("RM_CHECK|R5|430 s: idle; idle, input at 400 s; input every 10 s; input at 100 s|idle [\(self.describe(metrics[0]))] woken [\(self.describe(metrics[1]))] reading [\(self.describe(metrics[2]))] touched [\(self.describe(metrics[3]))]")
        XCTAssertEqual(metrics[0].count, 1, "an idle screen: one row, then parked")
        XCTAssertEqual(metrics[3].count, 1, "idle at the cap after input mid-read: parked at the first cap")
        XCTAssertEqual(metrics[1].count, 2, "the input at 400 s starts a new read")
        XCTAssertEqual(Double(metrics[1].last?.timeInViewMs ?? 0), 30_000, accuracy: 1_000)
        XCTAssertEqual(metrics[2].count, 2, "a read with input goes on at the cap")
        XCTAssertEqual(Double(metrics[2].reduce(0) { $0 + $1.timeInViewMs }), 430_000, accuracy: 1_000, "the two rows touch")
        XCTAssertGreaterThan(metrics[2].last?.activeTimeInViewMs ?? 0, 100_000, "active time over both")
    }

    #if TELEGRAM_NEWS_FEED_API
    private func event(_ id: Int64) throws -> PendingFeedEvent {
        return try XCTUnwrap(PendingFeedEvent(peerId: self.peer, messageId: 5, action: .openPost, surface: .feed, attribution: nil, durationMs: nil, eventTime: 1_800_000_000, randomId: id))
    }

    private func outboxFile() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("outbox.json")
    }

    // O1. An outbox file that cannot be read is replaced: later actions still go out.
    func testO1AnUnreadableOutboxDoesNotStopReporting() throws {
        let file = try self.outboxFile()
        try Data("not json".utf8).write(to: file)
        let delivered = Atomic<[Int64]>(value: [])
        let reporter = FeedEventReporter(file: file, batchDelay: 0.05, retryDelay: 0.1, send: { events in
            let _ = delivered.modify { $0 + events.map(\.randomId) }
            return .single(.accepted)
        })
        reporter.enqueue(try self.event(1))
        reporter.enqueue(try self.event(2))
        self.run([], until: 3.0)
        let ids = delivered.with { $0 }
        let left = (try? Data(contentsOf: file)).flatMap { String(data: $0, encoding: .utf8) } ?? "-"
        print("RM_CHECK|O1|outbox file is not JSON, two actions, 3 s|delivered=\(ids) file=\(left)")
        XCTAssertEqual(ids, [1, 2])
    }

    // O2. No answer about a batch (a timeout, a 5xx) is no one event's fault: the same batch again after a backoff,
    // whole and in order, nothing dropped.
    func testO2NoAnswerKeepsTheBatchWhole() throws {
        let delivered = Atomic<[Int64]>(value: [])
        let batches = Atomic<[[Int64]]>(value: [])
        let reporter = FeedEventReporter(file: try self.outboxFile(), batchDelay: 0.05, retryDelay: 0.05, send: { events in
            if batches.modify({ $0 + [events.map(\.randomId)] }).count <= 3 {
                return .single(.retry)
            }
            let _ = delivered.modify { $0 + events.map(\.randomId) }
            return .single(.accepted)
        })
        for id in 1 ... 3 as ClosedRange<Int64> {
            reporter.enqueue(try self.event(id))
        }
        self.run([], until: 3.0)
        print("RM_CHECK|O2|three batches with no answer, then accepted|batches=\(batches.with { $0 }) delivered=\(delivered.with { $0 })")
        XCTAssertEqual(batches.with { $0 }, Array(repeating: [1, 2, 3], count: 4))
        XCTAssertEqual(delivered.with { $0 }, [1, 2, 3])
    }

    // O2, the answers (reads.md §5): ACCESS_DENIED drops the batch; any other 4xx, a bad peer among them, is a refusal
    // (counted toward dropping an event that keeps failing alone); a 5xx, a timeout, the client's transport error or
    // `false` is no answer; a flood wait says when to ask again.
    func testO2TheAnswers() {
        func answer(_ reply: Signal<Api.Bool, MTRpcError>) -> FeedEventReporter.DeliveryResult? {
            var result: FeedEventReporter.DeliveryResult?
            let _ = requestFeedEvents([], request: { _ in reply }).start(next: { result = $0 })
            return result
        }
        XCTAssertEqual(answer(.single(.boolFalse)), .retry)
        XCTAssertEqual(answer(.fail(MTRpcError(errorCode: 403, errorDescription: "ACCESS_DENIED"))), .denied)
        XCTAssertEqual(answer(.fail(MTRpcError(errorCode: 400, errorDescription: "PEER_ID_INVALID"))), .refused)
        XCTAssertEqual(answer(.fail(MTRpcError(errorCode: 400, errorDescription: "INPUT_METHOD_INVALID"))), .refused)
        XCTAssertEqual(answer(.fail(MTRpcError(errorCode: 406, errorDescription: "AUTH_KEY_DUPLICATED"))), .refused)
        XCTAssertEqual(answer(.fail(MTRpcError(errorCode: 500, errorDescription: "TL_PARSING_ERROR"))), .retry)
        XCTAssertEqual(answer(.fail(MTRpcError(errorCode: -503, errorDescription: "Timeout"))), .retry)
        XCTAssertEqual(answer(.fail(MTRpcError(errorCode: 500, errorDescription: "ENGINE_SWITCHED"))), .retry)
        XCTAssertEqual(answer(.fail(MTRpcError(errorCode: 420, errorDescription: "FLOOD_WAIT_7"))), .wait(7))
    }

    // O2: an event the server refuses every time (a 400 for an event it cannot take), then 50 actions: each is
    // delivered within a second of its creation, and the bad event is dropped at its third refusal alone.
    func testO2AnEventTheServerFailsOnDoesNotDelayTheOthers() throws {
        let file = try self.outboxFile()
        let created = Atomic<[Int64: Double]>(value: [:])
        let delays = Atomic<[Int64: Double]>(value: [:])
        let loneAttempts = Atomic<Int>(value: 0)
        let reporter = FeedEventReporter(file: file, batchDelay: 0.01, retryDelay: 0.05, send: { events in
            let ids = events.map(\.randomId)
            return requestFeedEvents(events.map { $0.apiEvent(peer: .inputPeerSelf) }, request: { _ in
                if ids.contains(1) {
                    if ids == [1] {
                        let _ = loneAttempts.modify { $0 + 1 }
                    }
                    return .fail(MTRpcError(errorCode: 400, errorDescription: "INPUT_INVALID"))
                }
                let now = CFAbsoluteTimeGetCurrent()
                let _ = delays.modify { delays in
                    var delays = delays
                    for id in ids {
                        delays[id] = now - (created.with { $0[id] } ?? now)
                    }
                    return delays
                }
                return .single(.boolTrue)
            })
        })
        reporter.enqueue(try self.event(1))
        var steps: [(Double, () -> Void)] = []
        for id in 2 ... 51 as ClosedRange<Int64> {
            let event = try self.event(id)
            steps.append((Double(id - 2) * 0.1, {
                let _ = created.modify { $0.merging([id: CFAbsoluteTimeGetCurrent()], uniquingKeysWith: { $1 }) }
                reporter.enqueue(event)
            }))
        }
        self.run(steps, until: 7.0)
        let delivered = delays.with { $0 }
        let left = (try? JSONDecoder().decode([PendingFeedEvent].self, from: Data(contentsOf: file)))?.map(\.randomId)
        print("RM_CHECK|O2|event 1 always refused with 400, then 50 actions 0.1 s apart|delivered=\(delivered.count) max delay=\(String(format: "%.2f", delivered.values.max() ?? -1)) s lone attempts of 1=\(loneAttempts.with { $0 }) left=\(left ?? [])")
        XCTAssertEqual(Set(delivered.keys), Set(2 ... 51 as ClosedRange<Int64>))
        XCTAssertLessThan(delivered.values.max() ?? 99, 1.0)
        XCTAssertEqual(loneAttempts.with { $0 }, 3)
        XCTAssertEqual(left, [])
    }

    // O2: `403 ACCESS_DENIED` (every non-developer until launch) drops the whole batch at once: no halving, no retry.
    // The next actions are sent as usual.
    func testO2AccessDeniedDropsTheBatch() throws {
        let attempts = Atomic<[[Int64]]>(value: [])
        let reporter = FeedEventReporter(file: try self.outboxFile(), batchDelay: 0.01, retryDelay: 0.01, send: { events in
            let ids = events.map(\.randomId)
            return requestFeedEvents(events.map { $0.apiEvent(peer: .inputPeerSelf) }, request: { _ in
                if attempts.modify({ $0 + [ids] }).count == 1 {
                    return .fail(MTRpcError(errorCode: 403, errorDescription: "ACCESS_DENIED"))
                }
                return .single(.boolTrue)
            })
        })
        for id in 1 ... 5 as ClosedRange<Int64> {
            reporter.enqueue(try self.event(id))
        }
        let sixth = try self.event(6)
        self.run([(1.0, { reporter.enqueue(sixth) })], until: 2.0)
        print("RM_CHECK|O2|ACCESS_DENIED on five, then one more|attempts=\(attempts.with { $0 })")
        XCTAssertEqual(attempts.with { $0 }, [[1, 2, 3, 4, 5], [6]])
    }

    // O2: an event older than T = 1 h by event_time is dropped before the send; a fresh one beside it is sent.
    func testO2AnEventOlderThanAnHourIsDroppedBeforeTheSend() throws {
        let sent = Atomic<[Int64]>(value: [])
        let reporter = FeedEventReporter(file: try self.outboxFile(), batchDelay: 0.01, retryDelay: 0.01, send: { events in
            let _ = sent.modify { $0 + events.map(\.randomId) }
            return .single(.accepted)
        })
        let now = Int32(Date().timeIntervalSince1970)
        for (id, age) in [(1, FeedEventReporter.maxAge + 5), (2, FeedEventReporter.maxAge - 60)] as [(Int64, Int32)] {
            reporter.enqueue(try XCTUnwrap(PendingFeedEvent(peerId: self.peer, messageId: 12, action: .openPost, surface: .feed, attribution: nil, durationMs: nil, eventTime: now - age, randomId: id)))
        }
        self.run([], until: 1.0)
        XCTAssertEqual(sent.with { $0 }, [2])
    }

    // O2: the end of an outage loses nothing. Twenty 500s (nothing taken), one accepted, then each event fails once
    // more: a 5xx is never a refusal, so all five are delivered.
    func testO2TheEndOfAnOutageLosesNothing() throws {
        let attempts = Atomic<Int>(value: 0)
        let leftovers = Atomic<Set<Int64>>(value: [])
        let delivered = Atomic<[Int64]>(value: [])
        let reporter = FeedEventReporter(file: try self.outboxFile(), batchDelay: 0.01, retryDelay: 0.001, send: { events in
            let ids = events.map(\.randomId)
            return requestFeedEvents(events.map { $0.apiEvent(peer: .inputPeerSelf) }, request: { _ in
                let attempt = attempts.modify { $0 + 1 }
                var refuses = attempt <= 20
                if attempt > 21 {
                    // After the first accept, each event is refused once more.
                    refuses = !leftovers.with { Set(ids).isSubset(of: $0) }
                    let _ = leftovers.modify { $0.union(ids) }
                }
                if refuses {
                    return .fail(MTRpcError(errorCode: 500, errorDescription: "INTERNAL"))
                }
                let _ = delivered.modify { $0 + ids }
                return .single(.boolTrue)
            })
        })
        for id in 1 ... 5 as ClosedRange<Int64> {
            reporter.enqueue(try self.event(id))
        }
        self.run([], until: 4.0)
        print("RM_CHECK|O2|end of an outage: 20 refusals, 1 accepted, each refused once more|attempts=\(attempts.with { $0 }) delivered=\(delivered.with { $0 })")
        XCTAssertEqual(delivered.with { $0 }.sorted(), [1, 2, 3, 4, 5])
    }

    // O2: a flaky server loses nothing and keeps the order. Event 1 fails with a 500 three times (alone, then with event
    // 2 behind it), then both are taken, 1 first: a 5xx is never counted, and never reorders the outbox.
    func testO2AFlakyServerLosesNothing() throws {
        let attemptsOfOne = Atomic<Int>(value: 0)
        let delivered = Atomic<[Int64]>(value: [])
        let reporter = FeedEventReporter(file: try self.outboxFile(), batchDelay: 0.01, retryDelay: 0.2, send: { events in
            let ids = events.map(\.randomId)
            return requestFeedEvents(events.map { $0.apiEvent(peer: .inputPeerSelf) }, request: { _ in
                if ids.contains(1) && attemptsOfOne.modify({ $0 + 1 }) <= 3 {
                    return .fail(MTRpcError(errorCode: 500, errorDescription: "INTERNAL"))
                }
                let _ = delivered.modify { $0 + ids }
                return .single(.boolTrue)
            })
        })
        reporter.enqueue(try self.event(1))
        let second = try self.event(2)
        self.run([(0.1, { reporter.enqueue(second) })], until: 2.0)
        print("RM_CHECK|O2|flaky: 1 fails three times, then 1 and 2 taken|attempts of 1=\(attemptsOfOne.with { $0 }) delivered=\(delivered.with { $0 })")
        XCTAssertEqual(delivered.with { $0 }, [1, 2])
    }

    // O2: a flood wait of 0 s still waits the base delay.
    func testO2AFloodWaitIsNeverZero() throws {
        let sent = Atomic<[(time: Double, eventTime: Int32)]>(value: [])
        let delivered = Atomic<[Int64]>(value: [])
        let reporter = FeedEventReporter(file: try self.outboxFile(), batchDelay: 0.01, retryDelay: 0.2, send: { events in
            let ids = events.map(\.randomId)
            return requestFeedEvents(events.map { $0.apiEvent(peer: .inputPeerSelf) }, request: { _ in
                let attempt = sent.modify { $0 + [(time: CFAbsoluteTimeGetCurrent(), eventTime: events.first?.eventTime ?? 0)] }.count
                if attempt == 1 {
                    return .single(.boolFalse)
                } else if attempt == 2 {
                    return .fail(MTRpcError(errorCode: 420, errorDescription: "FLOOD_WAIT_0"))
                }
                let _ = delivered.modify { $0 + ids }
                return .single(.boolTrue)
            })
        })
        reporter.enqueue(try self.event(1))
        self.run([], until: 2.0)
        let attempts = sent.with { $0 }
        let floodWait = attempts.count >= 3 ? attempts[2].time - attempts[1].time : 0
        print("RM_CHECK|O2|false, FLOOD_WAIT_0, true|attempts=\(attempts.count) wait after FLOOD_WAIT_0=\(String(format: "%.2f", floodWait)) s delivered=\(delivered.with { $0 })")
        XCTAssertEqual(delivered.with { $0 }, [1])
        XCTAssertGreaterThanOrEqual(floodWait, 0.19)
    }

    // O2: an event the server cannot take now (nine 503s, then a flood wait of 1 s) is kept, and the wait is honoured.
    func testO2ServerErrorsAndFloodWaitsDoNotDropAnEvent() throws {
        let attempts = Atomic<[Double]>(value: [])
        let delivered = Atomic<[Int64]>(value: [])
        let reporter = FeedEventReporter(file: try self.outboxFile(), batchDelay: 0.01, retryDelay: 0.001, send: { events in
            return requestFeedEvents(events.map { $0.apiEvent(peer: .inputPeerSelf) }, request: { _ in
                let attempt = attempts.modify { $0 + [CFAbsoluteTimeGetCurrent()] }.count
                if attempt <= 9 {
                    return .fail(MTRpcError(errorCode: 503, errorDescription: "SERVICE_UNAVAILABLE"))
                } else if attempt == 10 {
                    return .fail(MTRpcError(errorCode: 420, errorDescription: "FLOOD_WAIT_1"))
                }
                return .single(.boolTrue)
            })
            |> afterNext { result in
                if result == .accepted {
                    let _ = delivered.modify { $0 + events.map(\.randomId) }
                }
            }
        })
        reporter.enqueue(try self.event(1))
        self.run([], until: 3.0)
        let times = attempts.with { $0 }
        let wait = times.count >= 11 ? times[10] - times[9] : 0
        print("RM_CHECK|O2|nine 503s, then FLOOD_WAIT_1, then true|attempts=\(times.count) wait after the flood=\(String(format: "%.2f", wait)) s delivered=\(delivered.with { $0 })")
        XCTAssertEqual(delivered.with { $0 }, [1])
        XCTAssertGreaterThanOrEqual(wait, 1.0)
    }
    #endif
}
