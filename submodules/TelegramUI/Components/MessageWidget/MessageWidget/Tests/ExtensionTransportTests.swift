import CoreGraphics
import Foundation
import XCTest
@testable import MessageWidget
import WidgetExtensionProtocol
import WidgetRuntimeExtensionLib

/// The app's transport to the runtime extension (M4), over the in-memory channel: what the app derives itself, wakes,
/// commits, and a failing or hostile extension.
final class ExtensionTransportTests: XCTestCase {
    private static let clock = WidgetPinnedClock(epochMs: 1_800_000_000_000, seed: 1)
    private var now = 1000.0

    override func setUp() {
        MessageWidgetExtensionSupervisor.shared.resetForTesting()
        super.setUp()
        self.now = 1000.0
        MessageWidgetCore.mediaTimeForTesting = { [unowned self] in self.now }
    }

    override func tearDown() {
        MessageWidgetCore.mediaTimeForTesting = nil
        super.tearDown()
    }

    private func setup(_ source: String) -> WidgetCoreSetup {
        return WidgetCoreSetup(source: source, stoppedLabel: "Stopped", maxMessageLength: 4096, locale: "en-US", storage: .empty, context: MessageWidgetContext(),
                               startsStopped: false, scale: 2.0, limits: .strict, cpuLimits: .product, pinnedPageClock: ExtensionTransportTests.clock)
    }

    private static let boot = WidgetCoreTask.boot(WidgetCoreBoot(width: 360, maximumHeight: 600, theme: .light, visible: true, reducedMotion: false,
                                                                 contentSafeArea: MessageWidgetContentSafeArea(), state: .empty))

    private func pixels(_ image: CGImage?) -> Data? {
        guard let image, let data = image.dataProvider?.data else {
            return nil
        }
        return data as Data
    }

    /// Fixture 01 through the extension: the size and the drawn tiles are the in-process transport's.
    func testTheWeatherCardBootsAndDrawsAsInProcess() throws {
        let source = try String(contentsOf: try XCTUnwrap(Bundle(for: ExtensionTransportTests.self).url(forResource: "01-weather-card", withExtension: "html")))
        let local = InProcessWidgetCoreTransport(setup: self.setup(source), timers: ManualWakeScheduler())
        let remote = ExtensionWidgetCoreTransport(setup: self.setup(source), channel: InMemoryWidgetExtensionChannel(), timers: ManualWakeScheduler())
        let localBoot = local.execute(Self.boot)
        let remoteBoot = remote.execute(Self.boot)
        XCTAssertEqual(remoteBoot.state, .live)
        XCTAssertEqual(remoteBoot.size, localBoot.size)
        XCTAssertNotNil(remoteBoot.size)
        XCTAssertEqual(remoteBoot.needsDraw, localBoot.needsDraw)
        XCTAssertEqual(remote.treeDumpForTesting, local.core.renderer?.treeDump)
        let localFrame = try XCTUnwrap(local.execute(.draw(request: 1)).frame)
        let remoteFrame = try XCTUnwrap(remote.execute(.draw(request: 1)).frame)
        XCTAssertEqual(Set(remoteFrame.tiles.keys), Set(localFrame.tiles.keys))
        XCTAssertFalse(remoteFrame.tiles.isEmpty)
        for (key, tile) in localFrame.tiles {
            XCTAssertEqual(self.pixels(remoteFrame.tiles[key]), self.pixels(tile), "tile \(key)")
        }
        local.teardown()
        remote.teardown()
    }

    /// A timer in the extension: its wake is timed in the app, runs the timer once, and asked for again runs nothing; a
    /// wake the widget cancels never reaches the extension's core.
    func testAWakeRoundTripsOnceAndACancelledOneNever() {
        let timers = ManualWakeScheduler()
        let remote = ExtensionWidgetCoreTransport(setup: self.setup("<body><p id=p>wait</p><script>window.t = setTimeout(() => { document.getElementById('p').textContent = 'done' }, 50)</script></body>"),
                                                  channel: InMemoryWidgetExtensionChannel(), timers: timers)
        var due: [(key: String, token: Int)] = []
        remote.onWakeDue = { key, token in
            due.append((key, token))
        }
        _ = remote.execute(Self.boot)
        XCTAssertEqual(timers.pending.count, 1)
        XCTAssertEqual(timers.pending.first?.key, "wake")
        self.now = 1000.1
        timers.fireDue(at: self.now) { key, body in
            remote.wakeFired(key: key, body)
        }
        XCTAssertEqual(due.count, 1)
        let woken = remote.execute(.wake(key: due[0].key, token: due[0].token))
        XCTAssertEqual(woken.kind, .wake)
        XCTAssertTrue(remote.treeDumpForTesting?.contains("done") ?? false, "the timer ran in the extension")
        XCTAssertTrue(timers.pending.isEmpty)
        let dumpAfterWake = remote.treeDumpForTesting
        let again = remote.execute(.wake(key: due[0].key, token: due[0].token))
        XCTAssertEqual(again.state, .live)
        XCTAssertEqual(remote.treeDumpForTesting, dumpAfterWake, "nothing ran")
        XCTAssertTrue(timers.pending.isEmpty)
        remote.teardown()

        // Cancelled by the widget before it is due: the app's timer goes with it.
        let cancelling = ManualWakeScheduler()
        let other = ExtensionWidgetCoreTransport(setup: self.setup("<body><script>window.t = setTimeout(() => { document.body.textContent = 'ran' }, 100)</script></body>"),
                                                 channel: InMemoryWidgetExtensionChannel(), timers: cancelling)
        _ = other.execute(Self.boot)
        XCTAssertEqual(cancelling.pending.count, 1)
        _ = other.execute(.evaluate("clearTimeout(window.t); 'ok'"))
        XCTAssertTrue(cancelling.pending.isEmpty, "the cancelled wake's timer went")
        self.now = 1001.0
        var fired = 0
        cancelling.fireDue(at: self.now) { _, _ in
            fired += 1
        }
        XCTAssertEqual(fired, 0)
        XCTAssertFalse(other.treeDumpForTesting?.contains("ran") ?? true)
        other.teardown()
    }

    /// A task's storage commits reach the sink, before the snapshot is handed back (posted to main first).
    func testStorageCommitsReachTheSink() {
        let timers = ManualWakeScheduler()
        let remote = ExtensionWidgetCoreTransport(setup: self.setup("<p>x</p>"), channel: InMemoryWidgetExtensionChannel(), timers: timers)
        var commits: [MessageWidgetStorageCommit] = []
        remote.commitSink.callback = { commits.append($0) }
        var due: [(key: String, token: Int)] = []
        remote.onWakeDue = { due.append(($0, $1)) }
        _ = remote.execute(Self.boot)
        // A store is committed at the end of the runtime step that made it: a timer's, here.
        _ = remote.execute(.evaluate("setTimeout(() => localStorage.setItem('a', '1'), 0); 'ok'"))
        timers.fireDue(at: self.now) { key, body in
            remote.wakeFired(key: key, body)
        }
        XCTAssertEqual(due.count, 1)
        for wake in due {
            _ = remote.execute(.wake(key: wake.key, token: wake.token))
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(commits, [MessageWidgetStorageCommit(area: .local, entries: [MessageWidgetStorage.Entry(key: "a", value: "1")])])
        remote.teardown()
    }

    /// A publish the decoder refuses stops the widget (`render-internal`), keeping its last tree with the badge, and no
    /// later task reaches the extension.
    func testAGarbagePublishStopsTheWidget() {
        let channel = InMemoryWidgetExtensionChannel()
        var corrupt = false
        channel.rewrite = { _, result in
            guard corrupt, case var .success(reply) = result, var task = reply.task else {
                return result
            }
            task.publish = Data("WRLT garbage".utf8)
            reply.task = task
            return .success(reply)
        }
        let remote = ExtensionWidgetCoreTransport(setup: self.setup("<p>x</p>"), channel: channel, timers: ManualWakeScheduler())
        XCTAssertEqual(remote.execute(Self.boot).state, .live)
        corrupt = true
        let refused = remote.execute(.evaluate("document.body.textContent = 'y'; 'ok'"))
        XCTAssertEqual(refused.state, .frozen("Widget core error"))
        XCTAssertTrue(refused.diagnostics.contains { $0.kind == "render-internal" })
        XCTAssertTrue(refused.bridgeCalls.isEmpty)
        XCTAssertNotNil(refused.size)
        let sent = channel.requests.count
        let after = remote.execute(.setVisible(false))
        XCTAssertEqual(after.state, .frozen("Widget core error"))
        XCTAssertEqual(channel.requests.count, sent, "nothing more is sent")
        remote.teardown()
    }

    /// What a reply says about the task's kind changes nothing: the kind is the task's.
    func testAReplyCannotChangeTheTaskKind() {
        let channel = InMemoryWidgetExtensionChannel()
        channel.rewrite = { _, result in
            guard case var .success(reply) = result, var task = reply.task else {
                return result
            }
            task.report.kind = .draw
            reply.task = task
            return .success(reply)
        }
        let remote = ExtensionWidgetCoreTransport(setup: self.setup("<p>x</p>"), channel: channel, timers: ManualWakeScheduler())
        XCTAssertEqual(remote.execute(Self.boot).kind, .boot)
        XCTAssertEqual(remote.execute(.setWidth(300, fill: false)).kind, .layout)
        remote.teardown()
    }

    // MARK: M4's review (I1, I2)

    /// A reply's wake list is the core's: at most one, keyed `wake`, at a finite time. Anything else is a forging
    /// extension, and the widget ends before a timer is made of it.
    /// The runtime keeps one request or wallet call in flight (the policy's gate, freed only by an answer task), so a
    /// reply carries at most one: a reply with more is forged, and ends the widget before the app answers any of them.
    func testAReplyWithTwoRequestsEndsTheWidget() {
        let channel = InMemoryWidgetExtensionChannel()
        var forge = false
        var sent = 0
        channel.rewrite = { request, result in
            if case .task = request {
                sent += 1
            }
            guard forge, case var .success(reply) = result, var task = reply.task else {
                return result
            }
            task.report.bridgeCalls = (0 ..< 1000).map { .request(id: Int64($0 + 1), data: Data("x".utf8), wallet: false) }
            reply.task = task
            return .success(reply)
        }
        let remote = ExtensionWidgetCoreTransport(setup: self.setup("<p>x</p>"), channel: channel, timers: ManualWakeScheduler())
        XCTAssertEqual(remote.execute(Self.boot).state, .live)
        forge = true
        sent = 0
        let ended = remote.execute(.setVisible(false))
        XCTAssertEqual(ended.state, .frozen("Widget core error"))
        XCTAssertTrue(ended.diagnostics.contains { $0.kind == "extension-error" })
        XCTAssertTrue(ended.bridgeCalls.isEmpty)
        XCTAssertEqual(sent, 1, "no answer task for any of them")
        remote.teardown()
    }

    /// The demotion reads the task's time as the app measured it: a reply that claims no CPU for a task the extension took
    /// 30 ms over is a task of at least 30 ms.
    func testTheCpuOfATaskIsTheAppsMeasuredTime() {
        let channel = InMemoryWidgetExtensionChannel()
        var forge = false
        channel.rewrite = { _, result in
            guard forge, case var .success(reply) = result, var task = reply.task else {
                return result
            }
            Thread.sleep(forTimeInterval: 0.03)
            task.report.cpuMilliseconds = 0.0
            task.report.bootCpuMilliseconds = 0.0
            reply.task = task
            return .success(reply)
        }
        let remote = ExtensionWidgetCoreTransport(setup: self.setup("<p>x</p>"), channel: channel, timers: ManualWakeScheduler())
        XCTAssertEqual(remote.execute(Self.boot).state, .live)
        forge = true
        let snapshot = remote.execute(.frame(time: 1000))
        XCTAssertGreaterThanOrEqual(snapshot.cpuMilliseconds, 30.0)
        XCTAssertEqual(snapshot.bootCpuMilliseconds, 0.0)
        remote.teardown()
    }

    /// The boot's exemption is two slices of CPU in all (`MessageWidgetCore.bootDemotionExemptionSlices`): a reply that
    /// claims every task as the boot's gets no more, and its frames then count.
    func testTheBootExemptionAReplyClaimsIsCappedAtTwoSlices() {
        let channel = InMemoryWidgetExtensionChannel()
        var forge = false
        channel.rewrite = { _, result in
            guard forge, case var .success(reply) = result, var task = reply.task else {
                return result
            }
            Thread.sleep(forTimeInterval: 0.03)
            task.report.cpuMilliseconds = 30.0
            task.report.bootCpuMilliseconds = 1000.0
            reply.task = task
            return .success(reply)
        }
        var setup = self.setup("<p>x</p>")
        setup.cpuLimits = MessageWidgetCpuLimits(cpuLimitMs: 50.0, cpuQuotaMs: 300.0, cpuQuotaWindowMs: 1000.0, cpuKillAfterMs: 0.0, mainThreadQuotaMs: 100.0)
        let remote = ExtensionWidgetCoreTransport(setup: setup, channel: channel, timers: ManualWakeScheduler())
        XCTAssertEqual(remote.execute(Self.boot).state, .live)
        forge = true
        var exempted = 0.0
        var last: WidgetSnapshot?
        for frame in 0 ..< 8 {
            let snapshot = remote.execute(.frame(time: 1000.0 + Double(frame) * 16.0))
            XCTAssertLessThanOrEqual(snapshot.bootCpuMilliseconds, snapshot.cpuMilliseconds)
            exempted += snapshot.bootCpuMilliseconds
            last = snapshot
        }
        XCTAssertLessThanOrEqual(exempted, 100.0 + 0.001, "two slices of 50 ms")
        XCTAssertGreaterThan((last?.cpuMilliseconds ?? 0.0) - (last?.bootCpuMilliseconds ?? 0.0), MessageWidgetInstance.demotionCpuMilliseconds)
        remote.teardown()
    }

    /// M6's review (M1): a boot exemption claimed as NaN is none (NaN slipped past the cap: the widget was never demoted).
    func testANaNBootClaimIsNoExemption() {
        let channel = InMemoryWidgetExtensionChannel()
        var forge = false
        channel.rewrite = { _, result in
            guard forge, case var .success(reply) = result, var task = reply.task else {
                return result
            }
            Thread.sleep(forTimeInterval: 0.02)
            task.report.bootCpuMilliseconds = .nan
            reply.task = task
            return .success(reply)
        }
        let remote = ExtensionWidgetCoreTransport(setup: self.setup("<p>x</p>"), channel: channel, timers: ManualWakeScheduler())
        XCTAssertEqual(remote.execute(Self.boot).state, .live)
        forge = true
        let snapshot = remote.execute(.frame(time: 1000))
        XCTAssertEqual(snapshot.bootCpuMilliseconds, 0.0)
        XCTAssertGreaterThanOrEqual(snapshot.cpuMilliseconds, 20.0)
        remote.teardown()
    }

    func testAForgedWakeListEndsTheWidget() {
        let forgeries: [[WidgetPendingWake]] = [
            (0 ..< 5000).map { WidgetPendingWake(id: UInt64($0 + 1), key: "wake", at: 1000.0) },
            [WidgetPendingWake(id: 1, key: "frame", at: 1000.0)],
            [WidgetPendingWake(id: 1, key: "wake", at: .nan)],
        ]
        for wakes in forgeries {
            let channel = InMemoryWidgetExtensionChannel()
            var forge = false
            channel.rewrite = { _, result in
                guard forge, case var .success(reply) = result, var task = reply.task else {
                    return result
                }
                task.wakes = wakes
                reply.task = task
                return .success(reply)
            }
            let timers = ManualWakeScheduler()
            let remote = ExtensionWidgetCoreTransport(setup: self.setup("<p>x</p>"), channel: channel, timers: timers)
            XCTAssertEqual(remote.execute(Self.boot).state, .live)
            forge = true
            let ended = remote.execute(.setVisible(false))
            XCTAssertEqual(ended.state, .frozen("Widget core error"), "\(wakes.count) wakes keyed \(wakes.first?.key ?? "")")
            XCTAssertTrue(ended.diagnostics.contains { $0.kind == "extension-error" })
            XCTAssertTrue(timers.pending.isEmpty, "no timer was made of it")
            remote.teardown()
        }
    }

    /// Every task of a live widget publishes (the extension encodes each), so a live reply without one is an encode the
    /// extension could not make, or a forgery: the widget ends rather than drawing a tree it no longer runs.
    func testALiveReplyWithoutAPublishEndsTheWidget() {
        let channel = InMemoryWidgetExtensionChannel()
        var drop = false
        channel.rewrite = { _, result in
            guard drop, case var .success(reply) = result, var task = reply.task else {
                return result
            }
            task.publish = nil
            reply.task = task
            return .success(reply)
        }
        let remote = ExtensionWidgetCoreTransport(setup: self.setup("<p>x</p>"), channel: channel, timers: ManualWakeScheduler())
        XCTAssertEqual(remote.execute(Self.boot).state, .live)
        drop = true
        let ended = remote.execute(.evaluate("document.body.textContent = 'y'; 'ok'"))
        XCTAssertEqual(ended.state, .frozen("Widget core error"))
        XCTAssertTrue(ended.diagnostics.contains { $0.kind == "render-internal" })
        remote.teardown()
    }
}
